import Core
import Foundation
import SotoS3
import VFS

/// Copy, move and delete: all done key by key, since S3 has neither folders nor rename.
public extension S3Provider {
    /// Copies a file on the server (no download). Objects over ``S3Tuning/singleCopyLimit`` are
    /// copied in parts. Progress is reported per part.
    func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) async throws {
        let source = try await stat(from)
        guard source.kind == .file, let sourceLocation = mapper.location(from) else {
            throw VFSError.isADirectory(from)
        }
        guard let target = mapper.location(to), !target.isBucketRoot else { throw VFSError.isADirectory(to) }
        let replacing = try await existing(to) != nil
        try await checkDestination(to, overwrite: options.overwrite)
        try Task.checkCancellation()
        do {
            let s3 = try await ready()
            try await copyObject(sourceLocation, to: target, size: source.size ?? 0, s3, progress: progress)
            if Task.isCancelled, !replacing {
                // Cancelled while the last request ran: undo, so a cancelled copy leaves nothing.
                // (A replaced file can't be brought back, so that copy stands.) A fresh task, since
                // requests in this cancelled one would fail before reaching the server.
                let undo = Task { _ = try? await s3.deleteObject(.init(bucket: target.bucket, key: target.key)) }
                await undo.value
                throw CancellationError()
            }
        } catch {
            throw S3Errors.vfs(error, to)
        }
    }

    /// Moves a file or folder: copies everything, then deletes the source. Not atomic: if it
    /// fails mid-way, the source is still complete and the destination may be partial.
    func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        guard let source = mapper.location(from), let target = mapper.location(to),
              !source.isBucketRoot, !target.isBucketRoot
        else { throw VFSError.unsupported(String(localized: "Move", bundle: .module)) }
        let item = try await stat(from)
        if try await existing(to) != nil {
            throw VFSError.alreadyExists(to)
        }
        if let parent = to.parent, try await existing(parent)?.kind != .directory {
            throw VFSError.notFound(parent)
        }
        do {
            let s3 = try await ready()
            if item.kind == .file {
                try await copyObject(source, to: target, size: item.size ?? 0, s3, progress: { _ in })
                _ = try await s3.deleteObject(.init(bucket: source.bucket, key: source.key))
                return
            }
            let keys = try await allKeys(under: source, s3)
            for object in keys {
                try Task.checkCancellation()
                let newKey = source.replacingPrefix(source.childPrefix, with: target.childPrefix, in: object.key)
                try await copyObject(
                    S3Location(bucket: source.bucket, key: object.key),
                    to: S3Location(bucket: target.bucket, key: newKey),
                    size: object.size, s3, progress: { _ in }
                )
            }
            try await deleteKeys(keys.map(\.key), bucket: source.bucket, s3)
        } catch {
            throw S3Errors.vfs(error, from)
        }
    }

    /// Deletes a file, or a folder with every key under it. Buckets can't be deleted here.
    func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard let location = mapper.location(path), !location.isBucketRoot else {
            throw VFSError.unsupported(String(localized: "Delete", bundle: .module))
        }
        let item = try await stat(path)
        do {
            let s3 = try await ready()
            guard item.kind == .directory else {
                _ = try await s3.deleteObject(.init(bucket: location.bucket, key: location.key))
                return
            }
            let keys = try await allKeys(under: location, s3).map(\.key)
            if !recursive, keys.contains(where: { $0 != location.childPrefix }) {
                throw VFSError.directoryNotEmpty(path)
            }
            try await deleteKeys(keys, bucket: location.bucket, s3)
        } catch {
            throw S3Errors.vfs(error, path)
        }
    }
}

extension S3Provider {
    struct Key {
        let key: String
        let size: Int64
    }

    /// Every key under a folder (its marker included), all pages.
    func allKeys(under folder: S3Location, _ s3: S3) async throws -> [Key] {
        var keys: [Key] = []
        var token: String?
        repeat {
            try Task.checkCancellation()
            let page = try await s3.listObjectsV2(.init(
                bucket: folder.bucket, continuationToken: token, maxKeys: tuning.pageSize, prefix: folder.childPrefix
            ))
            keys += (page.contents ?? []).compactMap { object in
                object.key.map { Key(key: $0, size: object.size ?? 0) }
            }
            token = page.isTruncated == true ? page.nextContinuationToken : nil
        } while token != nil
        return keys
    }

    /// Deletes keys, 1000 per request (S3's limit). Keys a request couldn't delete are reported.
    func deleteKeys(_ keys: [String], bucket: String, _ s3: S3) async throws {
        for start in stride(from: 0, to: keys.count, by: 1000) {
            let batch = keys[start ..< min(start + 1000, keys.count)]
            let output = try await s3.deleteObjects(.init(
                bucket: bucket,
                delete: .init(objects: batch.map { S3.ObjectIdentifier(key: $0) }, quiet: true)
            ))
            if let failure = output.errors?.first {
                throw RemoteError.serverFailure(failure.message ?? failure.code ?? "DeleteObjects")
            }
        }
    }

    /// Server-side copy of one object. Big objects go through a multipart upload that is aborted
    /// on failure or cancellation, so no orphan parts are left.
    func copyObject(
        _ source: S3Location,
        to target: S3Location,
        size: Int64,
        _ s3: S3,
        progress: @Sendable (Int64) -> Void
    ) async throws {
        if size <= tuning.singleCopyLimit {
            _ = try await s3.copyObject(.init(bucket: target.bucket, copySource: source.copySource, key: target.key))
            progress(size)
            return
        }
        let upload = try await s3.createMultipartUpload(.init(bucket: target.bucket, key: target.key))
        guard let uploadID = upload.uploadId else { throw RemoteError.protocolError("no upload id") }
        do {
            var parts: [S3.CompletedPart] = []
            var offset: Int64 = 0
            while offset < size {
                try Task.checkCancellation()
                let end = min(offset + tuning.copyPartSize, size)
                let number = parts.count + 1
                let output = try await s3.uploadPartCopy(.init(
                    bucket: target.bucket, copySource: source.copySource,
                    copySourceRange: "bytes=\(offset)-\(end - 1)", key: target.key,
                    partNumber: number, uploadId: uploadID
                ))
                parts.append(.init(eTag: output.copyPartResult.eTag, partNumber: number))
                offset = end
                progress(offset)
            }
            try Task.checkCancellation()
            _ = try await s3.completeMultipartUpload(.init(
                bucket: target.bucket, key: target.key, multipartUpload: .init(parts: parts), uploadId: uploadID
            ))
        } catch {
            // A fresh task, so the abort is sent even though this one is cancelled.
            let abort = Task {
                _ = try? await s3.abortMultipartUpload(.init(
                    bucket: target.bucket,
                    key: target.key,
                    uploadId: uploadID
                ))
            }
            await abort.value
            throw error
        }
    }
}

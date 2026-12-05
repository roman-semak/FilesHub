import Connections
import Core
import Foundation
import os
import SotoS3
import VFS

/// Amazon S3 or an S3-compatible service through Soto (ADR 0010).
///
/// S3's quirks are modelled, not hidden:
/// - **No folders.** A folder is a key prefix; `makeDirectory` writes an empty `name/` marker so an
///   empty folder survives. A folder exists while it has a marker or any key under it.
/// - **No rename.** `move` copies, then deletes, and says so with ``ProviderCapabilities/moveIsCopy``.
///   Folders are copied completely before anything is deleted, so a failure leaves the source whole.
/// - **A file and a folder may share a name** (`a` and `a/…`). The folder wins in listings and
///   `stat`, and the file is logged, since two rows with one path would confuse every caller.
/// - **Modification times** are the upload time; S3 can't set them.
/// - Without a fixed bucket, `/` lists the buckets. `makeDirectory` there creates a bucket;
///   deleting a bucket isn't offered.
public actor S3Provider: FileSystemProvider, NativeCopyingProvider {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "s3")
    private static let bucketTaken: Set = ["BucketAlreadyExists", "BucketAlreadyOwnedByYou"]

    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess, .nativeCopy, .moveIsCopy]

    private let profile: ConnectionProfile
    private let context: S3ConnectionContext
    let tuning: S3Tuning
    let mapper: S3PathMapper
    private var session: S3Session?
    private var connecting: Task<S3Session, any Error>?

    /// Creates a provider for a saved S3 profile. Nothing connects until the first call.
    public init(profile: ConnectionProfile, context: S3ConnectionContext) {
        id = profile.providerID
        self.profile = profile
        self.context = context
        tuning = context.tuning
        mapper = S3PathMapper(fixedBucket: profile.bucket)
    }

    deinit {
        session?.shutdownNow()
    }

    // MARK: Connection

    /// Signs in now (e.g. for "Test connection") and returns the start folder (`/`).
    public func connect() async throws -> VFSPath {
        _ = try await ready()
        return .root
    }

    /// Closes the client; the next call signs in again.
    public func disconnect() async {
        connecting?.cancel()
        connecting = nil
        let old = session
        session = nil
        await old?.shutdown()
    }

    func ready() async throws -> S3 {
        if let session {
            return session.s3
        }
        if let connecting {
            return try await connecting.value.s3
        }
        let login = S3Login(profile: profile, context: context)
        // Shared, so a listing and a copy starting together sign in once.
        let task = Task { try await login.run() }
        connecting = task
        defer { connecting = nil }
        let ready = try await task.value
        session = ready
        return ready.s3
    }

    // MARK: Listing

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.list(path) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: S3Errors.vfs(error, path))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Lists one page at a time, so the first rows show before a huge folder is read.
    private func list(_ path: VFSPath, yield: ([FileItem]) -> Void) async throws {
        let s3 = try await ready()
        guard let location = mapper.location(path) else {
            try await yield(listBuckets(s3))
            return
        }
        let prefix = location.childPrefix
        var token: String?
        var foundAnything = false
        repeat {
            try Task.checkCancellation()
            let page = try await s3.listObjectsV2(.init(
                bucket: location.bucket, continuationToken: token, delimiter: "/",
                maxKeys: tuning.pageSize, prefix: prefix
            ))
            foundAnything = foundAnything || !(page.contents ?? []).isEmpty || !(page.commonPrefixes ?? []).isEmpty
            let items = items(in: page, location: location)
            if !items.isEmpty {
                yield(items)
            }
            token = page.isTruncated == true ? page.nextContinuationToken : nil
        } while token != nil
        if !foundAnything, !location.isBucketRoot {
            // Nothing under the prefix: either a file or nothing at all.
            if await (try? head(location, s3)) != nil {
                throw VFSError.notADirectory(path)
            }
            throw VFSError.notFound(path)
        }
    }

    private func items(in page: S3.ListObjectsV2Output, location: S3Location) -> [FileItem] {
        let prefix = location.childPrefix
        var folders: [FileItem] = []
        var folderNames = Set<String>()
        for common in page.commonPrefixes ?? [] {
            guard let full = common.prefix, full.hasSuffix("/") else { continue }
            let key = String(full.dropLast())
            guard let path = mapper.path(bucket: location.bucket, key: key) else { continue }
            folderNames.insert(String(key.dropFirst(prefix.count)))
            folders.append(FileItem(path: path, kind: .directory))
        }
        var files: [FileItem] = []
        for object in page.contents ?? [] {
            guard let key = object.key, key != prefix, !key.hasSuffix("/") else { continue }
            if folderNames.contains(String(key.dropFirst(prefix.count))) {
                Self.logger.notice("S3 key is both a file and a folder; showing the folder")
                continue
            }
            guard let path = mapper.path(bucket: location.bucket, key: key) else { continue }
            files.append(FileItem(path: path, kind: .file, size: object.size, modified: object.lastModified))
        }
        return folders + files
    }

    private func listBuckets(_ s3: S3) async throws -> [FileItem] {
        var items: [FileItem] = []
        var token: String?
        repeat {
            let page = try await s3.listBuckets(.init(continuationToken: token))
            for bucket in page.buckets ?? [] {
                guard let name = bucket.name, let path = try? VFSPath.root.appending(name) else { continue }
                items.append(FileItem(path: path, kind: .directory, modified: bucket.creationDate))
            }
            token = page.continuationToken
        } while token != nil
        return items
    }

    // MARK: Stat

    public func stat(_ path: VFSPath) async throws -> FileItem {
        do {
            let s3 = try await ready()
            guard let location = mapper.location(path) else { return FileItem(path: path, kind: .directory) }
            if location.isBucketRoot {
                _ = try await s3.headBucket(.init(bucket: location.bucket))
                return FileItem(path: path, kind: .directory)
            }
            // Folder first: when a file and a folder share the name, the folder wins (as in listings).
            if try await folderExists(location, s3) {
                return FileItem(path: path, kind: .directory)
            }
            let head = try await head(location, s3)
            return FileItem(path: path, kind: .file, size: head.contentLength, modified: head.lastModified)
        } catch {
            throw S3Errors.vfs(error, path)
        }
    }

    func head(_ location: S3Location, _ s3: S3) async throws -> S3.HeadObjectOutput {
        try await s3.headObject(.init(bucket: location.bucket, key: location.key))
    }

    func folderExists(_ location: S3Location, _ s3: S3) async throws -> Bool {
        let page = try await s3.listObjectsV2(.init(bucket: location.bucket, maxKeys: 1, prefix: location.childPrefix))
        return !(page.contents ?? []).isEmpty
    }

    /// `stat`, or `nil` when the path doesn't exist. Other errors are thrown.
    func existing(_ path: VFSPath) async throws -> FileItem? {
        do {
            return try await stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }

    // MARK: Reading and writing

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let range, range.isEmpty {
                        continuation.finish()
                        return
                    }
                    let s3 = try await self.ready()
                    guard let location = self.mapper.location(path), !location.isBucketRoot else {
                        throw VFSError.isADirectory(path)
                    }
                    let output = try await s3.getObject(.init(
                        bucket: location.bucket, key: location.key,
                        range: range.map { "bytes=\($0.lowerBound)-\($0.upperBound - 1)" }
                    ))
                    for try await buffer in output.body {
                        continuation.yield(Data(buffer.readableBytesView))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: S3Errors.vfs(error, path))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        guard let location = mapper.location(path), !location.isBucketRoot else { throw VFSError.isADirectory(path) }
        try await checkDestination(path, overwrite: options.overwrite)
        let s3 = try await ready()
        return S3FileWriter(s3: s3, location: location, path: path, partSize: tuning.partSize)
    }

    /// A file may be written at `path`: it's not a folder, it exists only if `overwrite`, and its
    /// parent folder exists. S3 itself would happily create keys under missing "folders".
    func checkDestination(_ path: VFSPath, overwrite: Bool) async throws {
        if let existing = try await existing(path) {
            if existing.kind == .directory {
                throw VFSError.isADirectory(path)
            }
            if !overwrite {
                throw VFSError.alreadyExists(path)
            }
        }
        if let parent = path.parent, try await existing(parent)?.kind != .directory {
            throw VFSError.notFound(parent)
        }
    }

    // MARK: Folders

    public func makeDirectory(_ path: VFSPath) async throws {
        guard let location = mapper.location(path) else { throw VFSError.alreadyExists(path) }
        do {
            let s3 = try await ready()
            if location.isBucketRoot {
                try await createBucket(location.bucket, path, s3)
                return
            }
            if try await existing(path) != nil {
                throw VFSError.alreadyExists(path)
            }
            if let parent = path.parent, try await existing(parent)?.kind != .directory {
                throw VFSError.notFound(parent)
            }
            _ = try await s3.putObject(.init(body: AWSHTTPBody(), bucket: location.bucket, key: location.childPrefix))
        } catch {
            throw S3Errors.vfs(error, path)
        }
    }

    private func createBucket(_ bucket: String, _ path: VFSPath, _ s3: S3) async throws {
        let region = profile.region ?? "us-east-1"
        // us-east-1 is the default and must not be named (AWS rejects it as a location constraint).
        // AWS answers "200 OK" to creating a bucket you already own in us-east-1, so ask first.
        if await (try? s3.headBucket(.init(bucket: bucket))) != nil {
            throw VFSError.alreadyExists(path)
        }
        let configuration = region == "us-east-1"
            ? nil : S3.CreateBucketConfiguration(locationConstraint: .init(rawValue: region))
        do {
            _ = try await s3.createBucket(.init(bucket: bucket, createBucketConfiguration: configuration))
        } catch let error as any AWSErrorType where Self.bucketTaken.contains(error.errorCode) {
            throw VFSError.alreadyExists(path)
        }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

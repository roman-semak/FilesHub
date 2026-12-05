import Core
import Foundation
import SotoS3
import UniformTypeIdentifiers
import VFS

/// Writes one S3 object.
///
/// S3 objects appear only when complete, so there is no `.dpart` temp file: a small file goes up
/// in one `PutObject` on commit; a big one in a multipart upload (parts of
/// ``S3Tuning/partSize``) that becomes visible on `CompleteMultipartUpload`. `abort` (and any
/// failure) aborts the upload, so no orphan parts keep costing storage.
actor S3FileWriter: FileWriter {
    private let s3: S3
    private let location: S3Location
    private let path: VFSPath
    private let partSize: Int
    private let contentType: String?
    private var buffer = Data()
    private var uploadID: String?
    private var parts: [S3.CompletedPart] = []
    private var isClosed = false

    init(s3: S3, location: S3Location, path: VFSPath, partSize: Int) {
        self.s3 = s3
        self.location = location
        self.path = path
        self.partSize = partSize
        contentType = UTType(filenameExtension: (path.name as NSString).pathExtension)?.preferredMIMEType
    }

    func write(_ data: Data) async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        buffer.append(data)
        do {
            while buffer.count >= partSize {
                let part = buffer.prefix(partSize)
                try await uploadPart(Data(part))
                buffer.removeFirst(partSize)
            }
        } catch {
            await abort()
            throw S3Errors.vfs(error, path)
        }
    }

    func commit() async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        do {
            if let uploadID {
                if !buffer.isEmpty || parts.isEmpty {
                    try await uploadPart(buffer)
                }
                _ = try await s3.completeMultipartUpload(.init(
                    bucket: location.bucket, key: location.key,
                    multipartUpload: .init(parts: parts), uploadId: uploadID
                ))
            } else {
                _ = try await s3.putObject(.init(
                    body: AWSHTTPBody(bytes: buffer), bucket: location.bucket,
                    contentType: contentType, key: location.key
                ))
            }
            isClosed = true
            buffer = Data()
        } catch {
            await abort()
            throw S3Errors.vfs(error, path)
        }
    }

    func abort() async {
        guard !isClosed else { return }
        isClosed = true
        buffer = Data()
        guard let uploadID else { return }
        // Not tied to the caller's cancellation: the abort must reach the server even when the
        // copy was cancelled, or the uploaded parts stay (and are billed) until a lifecycle rule.
        let s3 = s3, location = location
        let abortTask = Task {
            _ = try? await s3.abortMultipartUpload(.init(
                bucket: location.bucket,
                key: location.key,
                uploadId: uploadID
            ))
        }
        await abortTask.value
    }

    private func uploadPart(_ data: Data) async throws {
        try Task.checkCancellation()
        let uploadID = try await currentUploadID()
        let number = parts.count + 1
        let output = try await s3.uploadPart(.init(
            body: AWSHTTPBody(bytes: data), bucket: location.bucket, key: location.key,
            partNumber: number, uploadId: uploadID
        ))
        parts.append(.init(eTag: output.eTag, partNumber: number))
    }

    private func currentUploadID() async throws -> String {
        if let uploadID {
            return uploadID
        }
        let output = try await s3.createMultipartUpload(.init(
            bucket: location.bucket, contentType: contentType, key: location.key
        ))
        guard let id = output.uploadId else { throw RemoteError.protocolError("no upload id") }
        uploadID = id
        return id
    }
}

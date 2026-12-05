import Core
import Foundation
import VFS

/// Writes one Dropbox file.
///
/// Dropbox publishes a file only when its upload is committed, so there is no `.dpart` temp file
/// (the same reasoning as S3):
/// - up to ``DropboxTuning/uploadChunkSize`` the file goes up in one `files/upload` on commit;
/// - past it, every full chunk goes into an upload session as it arrives, and
///   `upload_session/finish` commits the rest. An unfinished session is invisible and expires.
///
/// Every call carries the `content_hash` of its bytes, so Dropbox rejects anything damaged on the
/// way; after the commit the whole file's hash is compared as well. Memory use stays at one chunk.
actor DropboxFileWriter: FileWriter {
    private let client: DropboxClient
    private let destination: VFSPath
    private let commitInfo: DropboxCommitInfo
    private let overwrite: Bool
    private let chunkSize: Int
    private var buffer = Data()
    private var sessionID: String?
    private var offset: Int64 = 0
    private var fileHash = DropboxContentHasher()
    private var isClosed = false

    init(client: DropboxClient, destination: VFSPath, options: WriteOptions) {
        self.client = client
        self.destination = destination
        overwrite = options.overwrite
        commitInfo = DropboxCommitInfo(
            path: DropboxAPI.path(destination), overwrite: options.overwrite, modified: options.modified
        )
        chunkSize = client.tuning.uploadChunkSize
    }

    func write(_ data: Data) async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        do {
            try Task.checkCancellation()
            buffer.append(data)
            fileHash.update(data)
            // Keep at least one byte back: the last call must carry data so "finish" isn't empty.
            while buffer.count > chunkSize {
                let chunk = buffer.prefix(chunkSize)
                try await send(Data(chunk))
                buffer.removeFirst(chunk.count)
            }
        } catch {
            close()
            throw mapped(error)
        }
    }

    /// Starts the upload session with the first chunk, or appends to it.
    private func send(_ chunk: Data) async throws {
        let hash = DropboxContentHasher.hash(chunk)
        if let sessionID {
            let cursor = DropboxSessionCursor(sessionID: sessionID, offset: offset)
            _ = try await client.upload(
                "files/upload_session/append_v2",
                DropboxSessionAppendArg(cursor: cursor, contentHash: hash),
                body: chunk, as: DropboxEmpty.self
            )
        } else {
            sessionID = try await client.upload(
                "files/upload_session/start", DropboxSessionStartArg(contentHash: hash),
                body: chunk, as: DropboxSessionStartResult.self
            ).sessionID
        }
        offset += Int64(chunk.count)
    }

    func commit() async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        let rest = buffer
        close()
        let stored: DropboxMetadata
        do {
            try Task.checkCancellation()
            let hash = DropboxContentHasher.hash(rest)
            if let sessionID {
                let cursor = DropboxSessionCursor(sessionID: sessionID, offset: offset)
                stored = try await client.upload(
                    "files/upload_session/finish",
                    DropboxSessionFinishArg(cursor: cursor, commit: commitInfo, contentHash: hash),
                    body: rest, as: DropboxMetadata.self
                )
            } else {
                stored = try await client.upload(
                    "files/upload", DropboxUploadArg(commit: commitInfo, contentHash: hash),
                    body: rest, as: DropboxMetadata.self
                )
            }
        } catch {
            throw mapped(error)
        }
        if let reported = stored.contentHash, reported != fileHash.finalize() {
            // Never expected (each call was checked); a new file we can't trust is removed.
            if !overwrite {
                await removeQuietly()
            }
            throw DropboxFailure.integrity.vfsError(destination)
        }
    }

    func abort() async {
        close()
    }

    private func close() {
        isClosed = true
        buffer = Data()
    }

    private func mapped(_ error: any Error) -> any Error {
        (error as? DropboxFailure)?.vfsError(destination) ?? error
    }

    /// Deletes the destination, even if the task that wrote it was cancelled.
    private func removeQuietly() async {
        let client = client
        let path = DropboxAPI.path(destination)
        let cleanup = Task { try? await client.rpc("files/delete_v2", DropboxPathArg(path: path)) }
        _ = await cleanup.value
    }
}

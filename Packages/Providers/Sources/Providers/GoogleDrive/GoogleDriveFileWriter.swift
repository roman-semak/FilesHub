import Core
import CryptoKit
import Foundation
import VFS

/// Writes one Drive file through a resumable upload.
///
/// Drive creates the file (or its new revision) only when the last chunk arrives, so there is no
/// `.dpart` temp file (the same reasoning as S3 and Dropbox): an unfinished session is invisible
/// and expires. Chunks are ``GoogleDriveTuning/uploadChunkSize`` bytes (a multiple of 256 KiB);
/// memory use stays at one chunk.
///
/// - A new file is created in its folder with the given name; overwriting uploads new content to
///   the existing file, which keeps its id (and Drive keeps the old revision for a while).
/// - Right before the last chunk of a new file, the folder is asked again whether the name was
///   taken meanwhile (Drive would happily make a duplicate).
/// - After the commit, Drive's `md5Checksum` is compared with the bytes sent. A new file that
///   doesn't match is deleted; an overwritten one can't be undone here and is reported.
actor GoogleDriveFileWriter: FileWriter {
    enum Target: Sendable {
        case create(parentID: String, name: String)
        case replace(fileID: String)
    }

    private let client: GoogleDriveClient
    private let destination: VFSPath
    private let target: Target
    private let modified: Date?
    private let chunkSize: Int
    private let onCommit: @Sendable (DriveFile) async -> Void
    private var buffer = Data()
    private var session: URL?
    private var offset: Int64 = 0
    private var md5 = Insecure.MD5()
    private var isClosed = false

    /// - Parameter onCommit: told about the stored file, so the provider's cache knows it.
    init(
        client: GoogleDriveClient, destination: VFSPath, target: Target, options: WriteOptions,
        onCommit: @escaping @Sendable (DriveFile) async -> Void
    ) {
        self.client = client
        self.destination = destination
        self.target = target
        modified = options.modified
        chunkSize = client.tuning.uploadChunkSize
        self.onCommit = onCommit
    }

    func write(_ data: Data) async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        do {
            try Task.checkCancellation()
            buffer.append(data)
            md5.update(data: data)
            // Keep at least one byte back: the last chunk must carry data so it can say the total.
            while buffer.count > chunkSize {
                try await sendChunk()
            }
        } catch {
            await fail()
            throw mapped(error)
        }
    }

    /// Sends one full chunk and drops what Drive confirms (it may keep less than was sent).
    private func sendChunk() async throws {
        let session = try await openSession()
        let chunk = Data(buffer.prefix(chunkSize))
        let result = try await client.sendChunk(session, chunk, at: offset, total: nil)
        guard case let .incomplete(received) = result, received > offset, received <= offset + Int64(chunk.count)
        else {
            throw GoogleDriveFailure.malformed("unexpected upload progress")
        }
        buffer.removeFirst(Int(received - offset))
        offset = received
    }

    private func openSession() async throws -> URL {
        if let session {
            return session
        }
        var metadata = DriveMetadata(modifiedTime: modified.map(GoogleDriveAPI.timestamp))
        var replacing: String?
        switch target {
        case let .create(parentID, name):
            metadata.name = name
            metadata.parents = [parentID]
        case let .replace(fileID):
            replacing = fileID
        }
        let opened = try await client.startUpload(replacing: replacing, metadata)
        session = opened
        return opened
    }

    func commit() async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        isClosed = true
        let stored: DriveFile
        do {
            try Task.checkCancellation()
            try await checkNameIsFree()
            stored = try await finish()
        } catch {
            await fail()
            throw mapped(error)
        }
        buffer = Data()
        let sent = md5.finalize().map { String(format: "%02x", $0) }.joined()
        if let reported = stored.md5Checksum, reported != sent {
            if case .create = target {
                await removeQuietly(stored.id)
            }
            throw GoogleDriveFailure.integrity.vfsError(destination)
        }
        await onCommit(stored)
    }

    /// Sends the rest with the total size, which makes Drive store the file.
    private func finish() async throws -> DriveFile {
        let session = try await openSession()
        let total = offset + Int64(buffer.count)
        while true {
            switch try await client.sendChunk(session, buffer, at: offset, total: total) {
            case let .finished(file):
                return file
            case let .incomplete(received):
                guard received > offset, received < total else {
                    throw GoogleDriveFailure.malformed("unexpected upload progress")
                }
                buffer.removeFirst(Int(received - offset))
                offset = received
            }
        }
    }

    /// Refuses to create a second item with the name, should one have appeared since `write`.
    private func checkNameIsFree() async throws {
        guard case let .create(parentID, name) = target else { return }
        let page = try await client.children(of: parentID, named: name, pageSize: 10, pageToken: nil)
        if page.files.contains(where: { DriveNode($0)?.shownName == name }) {
            throw VFSError.alreadyExists(destination)
        }
    }

    func abort() async {
        await fail()
    }

    /// Closes the writer and discards the upload session, even if the task was cancelled.
    private func fail() async {
        isClosed = true
        buffer = Data()
        guard let session else { return }
        self.session = nil
        let client = client
        let cleanup = Task { await client.cancelUpload(session) }
        await cleanup.value
    }

    private func mapped(_ error: any Error) -> any Error {
        (error as? GoogleDriveFailure)?.vfsError(destination) ?? error
    }

    /// Deletes a just-created file, even if the task that wrote it was cancelled.
    private func removeQuietly(_ id: String) async {
        let client = client
        let cleanup = Task { try? await client.delete(id) }
        _ = await cleanup.value
    }
}

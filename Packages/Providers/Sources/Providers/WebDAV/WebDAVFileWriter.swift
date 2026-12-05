import Core
import Foundation
import VFS

/// Writes one file on a WebDAV server without ever leaving a half-written destination.
///
/// Chunks are spooled to a local temp file first (URLSession can then send it, and send it again
/// if the server asks for the password mid-way). `commit` uploads it as `.<name>.dpart` next to the
/// destination and renames it with `MOVE` (`Overwrite: F` unless overwriting is allowed, so the
/// server refuses to replace a file that appeared meanwhile). Failures remove the `.dpart`.
actor WebDAVFileWriter: FileWriter {
    private let client: WebDAVClient
    private let destination: VFSPath
    private let overwrite: Bool
    private let spool: URL
    private var handle: FileHandle?
    private var isClosed = false

    init(client: WebDAVClient, destination: VFSPath, overwrite: Bool, spoolFolder: URL) throws {
        self.client = client
        self.destination = destination
        self.overwrite = overwrite
        try FileManager.default.createDirectory(at: spoolFolder, withIntermediateDirectories: true)
        spool = spoolFolder.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: spool.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw VFSError.permissionDenied(destination) }
        handle = try FileHandle(forWritingTo: spool)
    }

    func write(_ data: Data) async throws {
        guard !isClosed, let handle else { throw VFSError.writerClosed }
        try Task.checkCancellation()
        do {
            try handle.write(contentsOf: data)
        } catch {
            await abort()
            throw VFSError.underlying(path: destination, error: error)
        }
    }

    func commit() async throws {
        guard !isClosed, let handle else { throw VFSError.writerClosed }
        isClosed = true
        defer { removeSpool() }
        try? handle.close()
        self.handle = nil
        guard let parent = destination.parent else { throw VFSError.alreadyExists(destination) }
        let temp = try parent.appending(".\(destination.name).dpart")
        do {
            try Task.checkCancellation()
            try await client.put(fileAt: spool, to: client.url(temp))
        } catch let failure as WebDAVFailure {
            await deleteQuietly(temp)
            throw failure.vfsError(temp)
        } catch {
            await deleteQuietly(temp)
            throw error
        }
        do {
            try await client.transfer(
                "MOVE", from: client.url(temp), to: destination, folder: false, overwrite: overwrite
            )
        } catch let failure as WebDAVFailure {
            await deleteQuietly(temp)
            throw failure.vfsError(destination)
        } catch {
            await deleteQuietly(temp)
            throw error
        }
    }

    func abort() async {
        guard !isClosed else { return }
        isClosed = true
        try? handle?.close()
        handle = nil
        removeSpool()
    }

    private func removeSpool() {
        try? FileManager.default.removeItem(at: spool)
    }

    /// Removes the temp file on the server, even if the task that wrote it was cancelled.
    private func deleteQuietly(_ path: VFSPath) async {
        let client = client
        let cleanup = Task { _ = try? await client.send("DELETE", client.url(path)) }
        await cleanup.value
    }
}

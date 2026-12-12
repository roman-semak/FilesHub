import Core
import Foundation
import VFS

/// Uploads with `STOR` to `.<name>.<random>.dpart` while the caller writes chunks, then renames
/// it into place (CLAUDE.md: never leave a half-written destination).
///
/// Replacing: many servers rename over an existing file, some refuse. If the plain rename fails
/// while the destination exists, the old file is parked under a temp name, the new one renamed
/// in, and the parked one deleted; on failure the old file is put back.
actor FTPFileWriter: FileWriter {
    private let provider: FTPProvider
    private let destination: VFSPath
    private let tempPath: VFSPath
    private let options: WriteOptions
    private let channel: TransferChannel
    private let upload: Task<Void, any Error>
    private var isClosed = false
    /// Tests only: runs once the old file is parked and the new one isn't in place yet.
    private var didPark: (@Sendable () async -> Void)?

    private init(
        provider: FTPProvider, destination: VFSPath, tempPath: VFSPath, options: WriteOptions,
        channel: TransferChannel, upload: Task<Void, any Error>
    ) {
        self.provider = provider
        self.destination = destination
        self.tempPath = tempPath
        self.options = options
        self.channel = channel
        self.upload = upload
    }

    static func start(
        provider: FTPProvider, pool: FTPConnectionPool, server: FTPServer, destination: VFSPath, options: WriteOptions
    ) async throws -> FTPFileWriter {
        guard let parent = destination.parent else { throw VFSError.alreadyExists(destination) }
        let tempPath = try VFSPath(LocalFileWriter.temporaryPath(for: destination, in: parent))
        let channel = TransferChannel()
        // The upload runs for the writer's whole life, pulling chunks as `write` adds them.
        let upload = Task {
            do {
                try await pool.with { try await $0.store(server, path: tempPath, from: channel) }
            } catch let failure as FTPFailure {
                let error = failure.vfsError(path: destination)
                channel.finish(throwing: error)
                throw error
            } catch {
                channel.finish(throwing: error)
                throw error
            }
        }
        return FTPFileWriter(
            provider: provider, destination: destination, tempPath: tempPath, options: options,
            channel: channel, upload: upload
        )
    }

    deinit {
        // Dropped without commit/abort: stop the upload and delete the temp file in the background.
        guard !isClosed else { return }
        channel.cancel()
        upload.cancel()
        let provider = provider, tempPath = tempPath, upload = upload
        Task {
            _ = await upload.result
            try? await provider.deleteFile(tempPath, quietly: true)
        }
    }

    func write(_ data: Data) async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        do {
            try await channel.put(data)
        } catch {
            if let uploadError = await upload.result.error {
                throw FTPProvider.vfs(uploadError, destination)
            }
            throw FTPProvider.vfs(error, destination)
        }
    }

    func commit() async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        isClosed = true
        channel.finish()
        do {
            try await upload.value
            if let modified = options.modified {
                await provider.setModified(modified, of: tempPath)
            }
            try await publish()
        } catch {
            await deleteTempFile()
            throw FTPProvider.vfs(error, destination)
        }
    }

    /// Tests only, see ``didPark``.
    func onParked(_ hook: @escaping @Sendable () async -> Void) {
        didPark = hook
    }

    func abort() async {
        guard !isClosed else { return }
        isClosed = true
        channel.cancel()
        upload.cancel()
        _ = await upload.result
        await deleteTempFile()
    }

    /// Removes the temp file on the server, even if the task that wrote it was cancelled: a
    /// request made from a cancelled task is aborted before it is sent, so this uses its own task.
    private func deleteTempFile() async {
        let provider = provider, tempPath = tempPath
        let cleanup = Task { _ = try? await provider.deleteFile(tempPath, quietly: true) }
        await cleanup.value
    }

    private func publish() async throws {
        let exists = await (try? provider.stat(destination)) != nil
        if exists, !options.overwrite {
            throw VFSError.alreadyExists(destination)
        }
        do {
            try await provider.rename(tempPath, destination)
            return
        } catch {
            guard exists, let parent = destination.parent else { throw error }
            // Don't start moving the old file aside for a cancelled upload.
            try Task.checkCancellation()
            try await replaceByParking(in: parent)
        }
    }

    /// The server won't rename over a file: park the old one, rename in, delete the parked one.
    /// An error or a cancel puts the old file back (``ParkedReplace``).
    private func replaceByParking(in parent: VFSPath) async throws {
        let parked = try VFSPath(LocalFileWriter.temporaryPath(for: destination, in: parent) + "-old")
        let replacement = ParkedReplace(destination: destination, parked: parked)
        let provider = provider, temp = tempPath, destination = destination, didPark = didPark
        try await replacement.run(
            rename: { try await provider.rename($0, $1) },
            discard: { try await provider.deleteFile($0, quietly: true) },
            completed: { try await replacement.renamed(from: temp) { try await provider.exists($0) } },
            fill: {
                await didPark?()
                try await provider.rename(temp, destination)
            }
        )
    }
}

private extension Result {
    var error: Failure? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}

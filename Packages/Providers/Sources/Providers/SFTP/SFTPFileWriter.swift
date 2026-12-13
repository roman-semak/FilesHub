import Citadel
import Core
import Foundation
import NIOCore
import VFS

/// Uploads to `.<name>.<random>.dpart` next to the destination, then renames it into place
/// (CLAUDE.md: never leave a half-written destination).
///
/// SFTP v3 `rename` refuses to replace an existing file (OpenSSH), and Citadel doesn't offer
/// the `posix-rename@openssh.com` extension. So replacing parks the old file under a temp name,
/// renames the new one in, then removes the parked file. If the second rename fails, the old file
/// is put back. The destination is briefly missing, but never half-written.
actor SFTPFileWriter: FileWriter {
    /// Hands out a live client, reconnecting if needed. Used only to delete the temp file after
    /// the connection dropped, so an interrupted upload doesn't leave a `.dpart` on the server.
    typealias Reconnect = @Sendable () async throws -> SFTPClient

    private let sftp: SFTPClient
    private let reconnect: Reconnect
    private let destination: VFSPath
    private let tempPath: String
    private let options: WriteOptions
    private var file: UncheckedBox<SFTPFile>?
    private var offset: UInt64 = 0
    private var isClosed = false
    /// Tests only: runs once the old file is parked and the new one isn't in place yet.
    private var didPark: (@Sendable () async -> Void)?

    private init(
        sftp: SFTPClient,
        reconnect: @escaping Reconnect,
        destination: VFSPath,
        tempPath: String,
        options: WriteOptions,
        file: SFTPFile
    ) {
        self.sftp = sftp
        self.reconnect = reconnect
        self.destination = destination
        self.tempPath = tempPath
        self.options = options
        self.file = UncheckedBox(value: file)
    }

    static func open(
        sftp: SFTPClient,
        reconnect: @escaping Reconnect,
        destination: VFSPath,
        options: WriteOptions
    ) async throws -> SFTPFileWriter {
        guard let parent = destination.parent else { throw VFSError.alreadyExists(destination) }
        if let existing = try? await sftp.getAttributes(at: destination.string) {
            if FileItem(path: destination, sftp: existing)
                .kind == .directory
            {
                throw VFSError.isADirectory(destination)
            }
            if !options.overwrite {
                throw VFSError.alreadyExists(destination)
            }
        }
        let tempPath = LocalFileWriter.temporaryPath(for: destination, in: parent)
        do {
            let file = try await sftp.openFile(filePath: tempPath, flags: [.write, .create, .forceCreate])
            return SFTPFileWriter(
                sftp: sftp,
                reconnect: reconnect,
                destination: destination,
                tempPath: tempPath,
                options: options,
                file: file
            )
        } catch {
            let mapped = VFSError.sftp(error, path: parent)
            throw mapped.isNotFound ? VFSError.notFound(parent) : mapped
        }
    }

    deinit {
        // Safety net for a writer dropped without commit/abort: close and delete the temp file.
        // deinit can't await, so the cleanup runs in a new Task with copies of what it needs.
        guard !isClosed else { return }
        let sftp = sftp, reconnect = reconnect, tempPath = tempPath, file = file
        Task {
            try? await file?.value.close()
            await Self.removeTemp(tempPath, sftp: sftp, reconnect: reconnect)
        }
    }

    func write(_ data: Data) async throws {
        guard !isClosed, let file else { throw VFSError.writerClosed }
        do {
            try await file.value.write(ByteBuffer(bytes: data), at: offset)
        } catch {
            throw VFSError.sftp(error, path: destination)
        }
        offset += UInt64(data.count)
    }

    func commit() async throws {
        guard !isClosed, let file else { throw VFSError.writerClosed }
        isClosed = true
        self.file = nil
        do {
            try await file.value.close()
            if let modified = options.modified {
                try await sftp.setAttributes(
                    at: tempPath,
                    to: SFTPFileAttributes(accessModificationTime: .init(
                        accessTime: modified,
                        modificationTime: modified
                    ))
                )
            }
            try await publish()
        } catch {
            await Self.removeTemp(tempPath, sftp: sftp, reconnect: reconnect)
            throw VFSError.sftp(error, path: destination)
        }
    }

    /// Tests only, see ``didPark``.
    func onParked(_ hook: @escaping @Sendable () async -> Void) {
        didPark = hook
    }

    func abort() async {
        guard !isClosed else { return }
        isClosed = true
        try? await file?.value.close()
        file = nil
        await Self.removeTemp(tempPath, sftp: sftp, reconnect: reconnect)
    }

    /// Deletes the temp file; if the connection it was written over is gone, over a new one.
    private static func removeTemp(_ tempPath: String, sftp: SFTPClient, reconnect: Reconnect) async {
        do {
            try await sftp.remove(at: tempPath)
        } catch {
            guard !sftp.isActive else { return }
            try? await reconnect().remove(at: tempPath)
        }
    }

    private func publish() async throws {
        let exists = await (try? sftp.getAttributes(at: destination.string)) != nil
        guard exists else {
            do {
                try await sftp.rename(at: tempPath, to: destination.string)
            } catch {
                // Someone created the destination in the meantime: report it as such.
                if await (try? sftp.getAttributes(at: destination.string)) != nil {
                    throw VFSError.alreadyExists(destination)
                }
                throw error
            }
            return
        }
        guard options.overwrite, let parent = destination.parent else { throw VFSError.alreadyExists(destination) }
        try await replaceByParking(in: parent)
    }

    /// Parks the old file, renames the new one in, deletes the parked one. An error puts the old
    /// file back (``ParkedReplace``), over a new connection if this one dropped.
    private func replaceByParking(in parent: VFSPath) async throws {
        let parked = try VFSPath(LocalFileWriter.temporaryPath(for: destination, in: parent) + "-old")
        let temp = try VFSPath(tempPath)
        let replacement = ParkedReplace(destination: destination, parked: parked)
        let sftp = sftp, reconnect = reconnect, destination = destination, didPark = didPark
        try await replacement.run(
            rename: { from, to in
                do {
                    try await sftp.rename(at: from.string, to: to.string)
                } catch {
                    // Only the way back is retried on a new connection.
                    guard from == parked, !sftp.isActive else { throw error }
                    try await reconnect().rename(at: from.string, to: to.string)
                }
            },
            discard: { await Self.removeTemp($0.string, sftp: sftp, reconnect: reconnect) },
            completed: {
                try await replacement.renamed(from: temp) { path in
                    try await Self.exists(path, on: sftp.isActive ? sftp : reconnect())
                }
            },
            fill: {
                await didPark?()
                try await sftp.rename(at: temp.string, to: destination.string)
            }
        )
    }

    private static func exists(_ path: VFSPath, on client: SFTPClient) async throws -> Bool {
        do {
            _ = try await client.getAttributes(at: path.string)
            return true
        } catch {
            let mapped = VFSError.sftp(error, path: path)
            if mapped.isNotFound {
                return false
            }
            throw mapped
        }
    }
}

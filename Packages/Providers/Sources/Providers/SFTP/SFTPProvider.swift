import Citadel
import Connections
import Core
import Foundation
import NIOCore
import VFS

/// A server over SFTP (ADR 0007). One SSH connection per provider, opened on first use and
/// reopened on the next call if it dropped.
///
/// It's an `actor` because it owns mutable connection state. `id`, `capabilities`, `list`, `read`
/// and `watch` are `nonisolated`: the protocol needs them synchronously, and the streams they
/// return do their work in a `Task` that calls back into the actor.
public actor SFTPProvider: FileSystemProvider {
    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess]

    private let connector: SFTPConnector
    private let batchSize: Int
    private let chunkSize: Int
    private var session: SFTPConnector.Session?
    private var connecting: Task<SFTPConnector.Session, any Error>?

    /// Creates a provider for a saved profile. Nothing connects until the first call.
    public init(
        profile: ConnectionProfile,
        context: SFTPConnectionContext,
        batchSize: Int = 500,
        chunkSize: Int = 256 * 1024
    ) {
        id = profile.providerID
        connector = SFTPConnector(profile: profile, context: context)
        self.batchSize = max(1, batchSize)
        self.chunkSize = max(1, chunkSize)
    }

    // MARK: Connection

    /// Connects now (e.g. for "Test connection") and returns the server's start folder.
    public func connect() async throws -> VFSPath {
        let sftp = try await client()
        do {
            return try await VFSPath(sftp.getRealPath(atPath: "."))
        } catch let error as CoreError {
            throw RemoteError.protocolError(error.localizedDescription)
        } catch {
            throw VFSError.sftp(error, path: .root)
        }
    }

    /// Closes the connection. The next call reconnects.
    public func disconnect() async {
        connecting?.cancel()
        connecting = nil
        let current = session
        session = nil
        await current?.close()
    }

    private func client() async throws -> SFTPClient {
        if let session, session.sftp.isActive {
            return session.sftp
        }
        if let connecting {
            return try await connecting.value.sftp
        }
        if let stale = session {
            session = nil
            await stale.close()
        }
        let connector = connector
        // A shared Task: concurrent callers (a listing and a copy) wait for one login, not two.
        let task = Task { try await connector.connect() }
        connecting = task
        defer { connecting = nil }
        let newSession = try await task.value
        session = newSession
        return newSession.sftp
    }

    // MARK: Listing

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for batch in try await self.listAll(path) {
                        try Task.checkCancellation()
                        continuation.yield(batch)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: VFSError.sftp(error, path: path))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Citadel reads the whole directory before returning, so batches are cut afterwards.
    private func listAll(_ path: VFSPath) async throws -> [[FileItem]] {
        let sftp = try await client()
        let names: [SFTPMessage.Name]
        do {
            names = try await sftp.listDirectory(atPath: path.string)
        } catch {
            // OpenSSH answers "no such file" for opendir on a file, so check what the path is.
            if let attributes = try? await sftp.getAttributes(at: path.string),
               FileItem(path: path, sftp: attributes).kind != .directory
            {
                throw VFSError.notADirectory(path)
            }
            throw VFSError.sftp(error, path: path)
        }
        var items: [FileItem] = []
        for component in names.flatMap(\.components) where component.filename != "." && component.filename != ".." {
            guard let childPath = try? path.appending(component.filename) else { continue }
            items.append(FileItem(path: childPath, sftp: component.attributes))
        }
        return stride(from: 0, to: items.count, by: batchSize).map {
            Array(items[$0 ..< min($0 + batchSize, items.count)])
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        let sftp = try await client()
        do {
            return try await FileItem(path: path, sftp: sftp.getAttributes(at: path.string))
        } catch {
            throw VFSError.sftp(error, path: path)
        }
    }

    // MARK: Reading

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let sftp = try await self.client()
                    let chunkSize = self.chunkSize
                    try await sftp.withFile(filePath: path.string, flags: .read) { file in
                        var offset = max(0, range?.lowerBound ?? 0)
                        while true {
                            try Task.checkCancellation()
                            let wanted = range.map { min(Int64(chunkSize), $0.upperBound - offset) } ?? Int64(chunkSize)
                            guard wanted > 0 else { break }
                            let buffer = try await file.read(from: UInt64(offset), length: UInt32(wanted))
                            guard buffer.readableBytes > 0 else { break }
                            continuation.yield(Data(buffer.readableBytesView))
                            offset += Int64(buffer.readableBytes)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: VFSError.sftp(error, path: path))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Writing

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        let sftp = try await client()
        return try await SFTPFileWriter.open(
            sftp: sftp, reconnect: { try await self.client() }, destination: path, options: options
        )
    }

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        let sftp = try await client()
        if await (try? sftp.getAttributes(at: to.string)) != nil {
            throw VFSError.alreadyExists(to)
        }
        do {
            try await sftp.rename(at: from.string, to: to.string)
        } catch {
            if await (try? sftp.getAttributes(at: from.string)) == nil {
                throw VFSError.notFound(from)
            }
            if let parent = to.parent, await (try? sftp.getAttributes(at: parent.string)) == nil {
                throw VFSError.notFound(parent)
            }
            throw VFSError.sftp(error, path: from)
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        let sftp = try await client()
        // `remove` first: it deletes files and symlinks without following them.
        // Only if that fails do we look at what it is (SFTP's stat follows symlinks).
        do {
            try await sftp.remove(at: path.string)
            return
        } catch {
            let attributes: SFTPFileAttributes
            do {
                attributes = try await sftp.getAttributes(at: path.string)
            } catch {
                throw VFSError.sftp(error, path: path)
            }
            guard FileItem(path: path, sftp: attributes).kind == .directory
            else { throw VFSError.sftp(error, path: path) }
        }
        if recursive {
            for batch in try await listAll(path) {
                for child in batch {
                    try Task.checkCancellation()
                    try await deleteEntry(child, sftp: sftp)
                }
            }
        }
        do {
            try await sftp.rmdir(at: path.string)
        } catch {
            if !recursive, let children = try? await listAll(path), !children.isEmpty {
                throw VFSError.directoryNotEmpty(path)
            }
            throw VFSError.sftp(error, path: path)
        }
    }

    /// Deletes an item found by a listing (whose kind is from `lstat`, so symlinks stay symlinks).
    private func deleteEntry(_ item: FileItem, sftp: SFTPClient) async throws {
        if item.kind == .directory {
            try await delete(item.path, recursive: true)
        } else {
            do {
                try await sftp.remove(at: item.path.string)
            } catch {
                throw VFSError.sftp(error, path: item.path)
            }
        }
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        let sftp = try await client()
        do {
            try await sftp.createDirectory(atPath: path.string)
        } catch {
            if await (try? sftp.getAttributes(at: path.string)) != nil {
                throw VFSError.alreadyExists(path)
            }
            if let parent = path.parent, await (try? sftp.getAttributes(at: parent.string)) == nil {
                throw VFSError.notFound(parent)
            }
            throw VFSError.sftp(error, path: path)
        }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

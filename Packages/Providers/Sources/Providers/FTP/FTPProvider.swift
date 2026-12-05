import Connections
import Core
import Foundation
import VFS

/// An FTP or FTPS server through the system libcurl (ADR 0008).
///
/// Server quirks are modelled, not hidden:
/// - listings use `MLSD` when the server has it, else `LIST` in Unix or DOS format;
/// - `stat` uses `MLST`, else lists the parent folder;
/// - a rename that may not replace a file is done by parking the old file (see ``FTPFileWriter``);
/// - modification times are set with `MFMT` where supported, else left to the server.
public actor FTPProvider: FileSystemProvider {
    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess]

    private let login: FTPLogin
    private let pool: FTPConnectionPool
    private let batchSize: Int
    private var server: FTPServer?
    private var loggingIn: Task<FTPServer, any Error>?
    /// `nil` until we know; then whether the server understands MLSD / MLST.
    private var supportsMLSD: Bool?
    private var supportsMLST: Bool?

    /// Creates a provider for a saved FTP/FTPS profile. Nothing connects until the first call.
    public init(profile: ConnectionProfile, context: FTPConnectionContext, batchSize: Int = 500) {
        id = profile.providerID
        login = FTPLogin(profile: profile, context: context)
        pool = FTPConnectionPool(limit: context.maxConnections)
        self.batchSize = max(1, batchSize)
    }

    // MARK: Connection

    /// Logs in now (e.g. for "Test connection") and returns the start folder (`/`).
    public func connect() async throws -> VFSPath {
        _ = try await ready()
        return .root
    }

    /// Forgets the login; the next call logs in again.
    public func disconnect() {
        loggingIn?.cancel()
        loggingIn = nil
        server = nil
    }

    private func ready() async throws -> FTPServer {
        if let server {
            return server
        }
        if let loggingIn {
            return try await loggingIn.value
        }
        let login = login, pool = pool
        // Shared, so a listing and a copy starting together log in once.
        let task = Task { try await login.run(pool: pool) }
        loggingIn = task
        defer { loggingIn = nil }
        do {
            let ready = try await task.value
            server = ready
            return ready
        } catch let failure as FTPFailure {
            throw failure.remoteError ?? RemoteError.protocolError(failure.message)
        }
    }

    /// Runs a request on a pooled connection, mapping curl failures for `path`.
    ///
    /// `idempotent` requests (listings, `MLST`) are retried once if the connection
    /// broke: a server may have dropped an idle pooled connection. Commands that change something
    /// are not retried, since we can't know whether the server already ran them; nor are downloads,
    /// which may have streamed part of the file already (the user retries those).
    func request<T: Sendable>(
        _ path: VFSPath,
        idempotent: Bool = false,
        _ body: @Sendable (FTPConnection, FTPServer) async throws -> T
    ) async throws -> T {
        let server = try await ready()
        do {
            return try await pool.with { try await body($0, server) }
        } catch let failure as FTPFailure where idempotent && failure.remoteError == .connectionLost {
            do {
                return try await pool.with { try await body($0, server) }
            } catch let failure as FTPFailure {
                throw failure.vfsError(path: path)
            }
        } catch let failure as FTPFailure {
            throw failure.vfsError(path: path)
        }
    }

    // MARK: Listing

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let items = try await self.listAll(path)
                    let size = self.batchSize
                    for start in stride(from: 0, to: items.count, by: size) {
                        continuation.yield(Array(items[start ..< min(start + size, items.count)]))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.vfs(error, path))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func listAll(_ path: VFSPath) async throws -> [FileItem] {
        let entries: [FTPListingEntry]
        do {
            entries = try await listEntries(path)
        } catch {
            // 550 means "missing" or "not a folder": ask what the path is.
            if case .notFound = Self.vfs(error, path), path.parent != nil, let item = try? await stat(path),
               item.kind != .directory
            {
                throw VFSError.notADirectory(path)
            }
            throw error
        }
        if supportsMLSD == false, entries.count <= 1, let item = try? await stat(path), item.kind != .directory {
            // LIST of a file returns the file itself on many servers.
            throw VFSError.notADirectory(path)
        }
        return entries.compactMap { entry in
            (try? path.appending(entry.name)).map { FileItem(path: $0, entry: entry) }
        }
    }

    private func listEntries(_ path: VFSPath) async throws -> [FTPListingEntry] {
        if supportsMLSD != false {
            do {
                let text = try await request(path, idempotent: true) {
                    try await $0.listing($1, path: path, command: "MLSD")
                }
                supportsMLSD = true
                return FTPListingParser.parseMLSD(text)
            } catch let VFSError.unsupported(message) where supportsMLSD == nil {
                _ = message
                supportsMLSD = false
            }
        }
        let text = try await request(path, idempotent: true) { try await $0.listing($1, path: path, command: "LIST") }
        return FTPListingParser.parseLIST(text)
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        guard let parent = path.parent else { return FileItem(path: path, kind: .directory) }
        if supportsMLST != false {
            do {
                let reply = try await request(path, idempotent: true) { try await $0.commands(
                    $1,
                    ["MLST \(path.string)"]
                ) }
                supportsMLST = true
                if let entry = reply.lines.lazy.filter({ $0.hasPrefix(" ") }).compactMap(FTPListingParser.parseMLSxLine)
                    .first
                {
                    return FileItem(path: path, entry: entry)
                }
            } catch let VFSError.unsupported(message) where supportsMLST == nil {
                _ = message
                supportsMLST = false
            }
        }
        let siblings = try await listEntries(parent)
        guard let entry = siblings.first(where: { $0.name == path.name }) else { throw VFSError.notFound(path) }
        return FileItem(path: path, entry: entry)
    }

    // MARK: Reading and writing

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let channel = TransferChannel()
            let task = Task {
                if let range, range.isEmpty {
                    continuation.finish()
                    return
                }
                let download = Task {
                    defer { channel.finish() }
                    try await self.request(path) { try await $0.retrieve($1, path: path, range: range, into: channel) }
                }
                do {
                    while let chunk = try await channel.take() {
                        continuation.yield(chunk)
                    }
                    try await download.value
                    continuation.finish()
                } catch {
                    channel.cancel()
                    download.cancel()
                    let downloadError = await download.result.failure
                    continuation.finish(throwing: Self.vfs(downloadError ?? error, path))
                }
            }
            continuation.onTermination = { _ in
                channel.cancel()
                task.cancel()
            }
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        guard let parent = path.parent else { throw VFSError.alreadyExists(path) }
        if let existing = try? await stat(path) {
            if existing.kind == .directory {
                throw VFSError.isADirectory(path)
            }
            if !options.overwrite {
                throw VFSError.alreadyExists(path)
            }
        } else if await (try? stat(parent))?.kind != .directory {
            throw VFSError.notFound(parent)
        }
        let server = try await ready()
        return try await FTPFileWriter.start(
            provider: self, pool: pool, server: server, destination: path, options: options
        )
    }

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        if await (try? stat(to)) != nil {
            throw VFSError.alreadyExists(to)
        }
        do {
            try await rename(from, to)
        } catch {
            if await (try? stat(from)) == nil {
                throw VFSError.notFound(from)
            }
            if let parent = to.parent, await (try? stat(parent)) == nil {
                throw VFSError.notFound(parent)
            }
            throw error
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        let item = try await stat(path)
        guard item.kind == .directory else {
            try await deleteFile(path)
            return
        }
        let children = try await listAll(path)
        if !children.isEmpty, !recursive {
            throw VFSError.directoryNotEmpty(path)
        }
        for child in children {
            try Task.checkCancellation()
            if child.kind == .directory {
                try await delete(child.path, recursive: true)
            } else {
                try await deleteFile(child.path)
            }
        }
        _ = try await request(path) { try await $0.commands($1, ["RMD \(path.string)"]) }
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        do {
            _ = try await request(path) { try await $0.commands($1, ["MKD \(path.string)"]) }
        } catch {
            if await (try? stat(path)) != nil {
                throw VFSError.alreadyExists(path)
            }
            if let parent = path.parent, await (try? stat(parent)) == nil {
                throw VFSError.notFound(parent)
            }
            throw error
        }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

private extension Result {
    var failure: Failure? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}

extension FileItem {
    init(path: VFSPath, entry: FTPListingEntry) {
        self.init(
            path: path,
            kind: entry.kind,
            size: entry.size,
            modified: entry.modified,
            permissions: entry.permissions,
            symlinkTarget: entry.symlinkTarget
        )
    }
}

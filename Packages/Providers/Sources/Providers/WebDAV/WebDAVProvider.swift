import Connections
import Core
import Foundation
import VFS

/// A WebDAV server (Apache, nginx, Nextcloud, Synology…) over URLSession (ADR 0011).
///
/// - Listings are `PROPFIND` with `Depth: 1`, parsed by ``PropfindParser``.
/// - Uploads go to `.<name>.dpart`, then `MOVE` (see ``WebDAVFileWriter``).
/// - Copies stay on the server (`COPY`), and so do moves (`MOVE`, atomic on the server).
/// - Modification times are the server's; WebDAV has no portable way to set them.
/// - After `MOVE`/`COPY` the target is checked: some servers (wsgidav) mangle `?` in the
///   `Destination` header and would otherwise "succeed" under another name.
public actor WebDAVProvider: FileSystemProvider, NativeCopyingProvider {
    static let propfindBody = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:"><d:prop>\
    <d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:creationdate/>\
    </d:prop></d:propfind>
    """.utf8)

    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess, .nativeCopy]

    private let profile: ConnectionProfile
    private let context: WebDAVConnectionContext
    private let batchSize: Int
    private var client: WebDAVClient?
    private var connecting: Task<WebDAVClient, any Error>?

    /// Creates a provider for a saved WebDAV profile. Nothing connects until the first call.
    public init(profile: ConnectionProfile, context: WebDAVConnectionContext, batchSize: Int = 500) {
        id = profile.providerID
        self.profile = profile
        self.context = context
        self.batchSize = max(1, batchSize)
    }

    deinit {
        client?.invalidate()
    }

    // MARK: Connection

    /// Logs in now (e.g. for "Test connection") and returns the start folder (`/`).
    public func connect() async throws -> VFSPath {
        _ = try await ready()
        return .root
    }

    /// Ends the session; the next call logs in again.
    public func disconnect() {
        connecting?.cancel()
        connecting = nil
        client?.invalidate()
        client = nil
    }

    private func ready() async throws -> WebDAVClient {
        if let client {
            return client
        }
        if let connecting {
            return try await connecting.value
        }
        let login = WebDAVLogin(profile: profile, context: context)
        // Shared, so a listing and a copy starting together log in once.
        let task = Task { try await login.run() }
        connecting = task
        defer { connecting = nil }
        let ready = try await task.value
        client = ready
        return ready
    }

    /// Runs `body` with the client, mapping failures to errors about `path`.
    private func request<T>(_ path: VFSPath, _ body: (WebDAVClient) async throws -> T) async throws -> T {
        let client = try await ready()
        do {
            return try await body(client)
        } catch let failure as WebDAVFailure {
            throw failure.vfsError(path)
        }
    }

    // MARK: Listing

    private func propfind(_ path: VFSPath, depth: Int) async throws -> [PropfindEntry] {
        try await request(path) { client in
            let (data, _) = try await client.send(
                "PROPFIND", client.url(path), headers: ["Depth": "\(depth)", "Content-Type": "application/xml"],
                body: Self.propfindBody
            )
            guard let entries = PropfindParser.parse(data, base: client.base) else {
                throw WebDAVFailure.malformed("unreadable PROPFIND answer")
            }
            return entries
        }
    }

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
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func listAll(_ path: VFSPath) async throws -> [FileItem] {
        let entries = try await propfind(path, depth: 1)
        // The folder itself is one of the entries; servers differ in where they put it.
        if let own = entries.first(where: { $0.components == path.components }), !own.isCollection {
            throw VFSError.notADirectory(path)
        }
        return entries.compactMap { entry in
            guard entry.components.count == path.components.count + 1,
                  Array(entry.components.dropLast()) == path.components,
                  let name = entry.components.last, let child = try? path.appending(name)
            else { return nil }
            return FileItem(entry, path: child)
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        let entries = try await propfind(path, depth: 0)
        guard let entry = entries.first(where: { $0.components == path.components }) ?? entries.first else {
            throw VFSError.notFound(path)
        }
        return FileItem(entry, path: path)
    }

    private func existing(_ path: VFSPath) async throws -> FileItem? {
        do {
            return try await stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }

    // MARK: Reading and writing

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            if let range, range.isEmpty {
                continuation.finish()
                return
            }
            let receiver = WebDAVDownload(path: path, range: range, continuation: continuation)
            let task = Task {
                do {
                    let client = try await self.ready()
                    try Task.checkCancellation()
                    client.download(client.url(path), range: range, receiver: receiver)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                receiver.cancel()
            }
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        guard !path.isRoot else { throw VFSError.isADirectory(path) }
        try await checkDestination(path, overwrite: options.overwrite)
        let client = try await ready()
        return try WebDAVFileWriter(
            client: client, destination: path, overwrite: options.overwrite, spoolFolder: context.spoolFolder
        )
    }

    private func checkDestination(_ path: VFSPath, overwrite: Bool) async throws {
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

    // MARK: Changing

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        let item = try await stat(from)
        try await transfer("MOVE", from, to, folder: item.kind == .directory, overwrite: false)
    }

    /// `MOVE` or `COPY` on the server. `Overwrite: F` makes the server refuse an existing target (412).
    private func transfer(
        _ method: String,
        _ from: VFSPath,
        _ to: VFSPath,
        folder: Bool,
        overwrite: Bool
    ) async throws {
        if !overwrite, try await existing(to) != nil {
            throw VFSError.alreadyExists(to)
        }
        if let parent = to.parent, try await existing(parent)?.kind != .directory {
            throw VFSError.notFound(parent)
        }
        let client = try await ready()
        do {
            try await client.transfer(
                method, from: client.url(from, folder: folder), to: to, folder: folder, overwrite: overwrite
            )
        } catch let failure as WebDAVFailure {
            if case .status(404) = failure {
                throw VFSError.notFound(from)
            }
            throw failure.vfsError(to)
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard !path.isRoot else { throw VFSError.unsupported(String(localized: "Delete", bundle: .module)) }
        let item = try await stat(path)
        if item.kind == .directory, !recursive, try await !listAll(path).isEmpty {
            throw VFSError.directoryNotEmpty(path)
        }
        _ = try await request(path) { client in
            // DELETE on a folder removes everything in it (RFC 4918 §9.6.1).
            try await client.send("DELETE", client.url(path, folder: item.kind == .directory))
        }
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        guard !path.isRoot else { throw VFSError.alreadyExists(path) }
        let client = try await ready()
        do {
            try await client.send("MKCOL", client.url(path, folder: true))
        } catch WebDAVFailure.status(405) {
            // 405 Method Not Allowed: something already exists there.
            throw VFSError.alreadyExists(path)
        } catch let failure as WebDAVFailure {
            throw failure.vfsError(path)
        }
    }

    /// Copies a file on the server with `COPY`; nothing passes through this Mac.
    public func copy(
        _ from: VFSPath, to: VFSPath, options: WriteOptions, progress: @Sendable (Int64) -> Void
    ) async throws {
        let source = try await stat(from)
        guard source.kind == .file else { throw VFSError.isADirectory(from) }
        let replacing = try await existing(to)
        if replacing?.kind == .directory {
            throw VFSError.isADirectory(to)
        }
        if replacing != nil, !options.overwrite {
            throw VFSError.alreadyExists(to)
        }
        try Task.checkCancellation()
        try await transfer("COPY", from, to, folder: false, overwrite: options.overwrite)
        progress(source.size ?? 0)
        if Task.isCancelled, replacing == nil {
            // Cancelled while COPY ran: undo it, in a task that isn't cancelled itself.
            let client = try await ready()
            let undo = Task { _ = try? await client.send("DELETE", client.url(to)) }
            await undo.value
            throw CancellationError()
        }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

extension FileItem {
    init(_ entry: PropfindEntry, path: VFSPath) {
        self.init(
            path: path,
            kind: entry.isCollection ? .directory : .file,
            size: entry.isCollection ? nil : entry.size,
            modified: entry.modified,
            created: entry.created
        )
    }
}

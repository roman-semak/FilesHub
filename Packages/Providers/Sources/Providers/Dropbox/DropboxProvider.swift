import Connections
import Core
import Foundation
import VFS

/// A Dropbox account over the HTTP API v2, signed in with OAuth (ADR 0013).
///
/// Quirks, modelled rather than hidden:
/// - Paths are case-insensitive (but keep their case): `a.txt` and `A.txt` are the same file.
/// - Dropbox creates missing parent folders on upload, copy, move and mkdir; the provider checks
///   the parent first, so these behave like everywhere else.
/// - Copies (`copy_v2`) and moves (`move_v2`) stay on the server; moves are atomic.
/// - Reads are ranged requests on one revision of the file (`rev:…`), so a file changed while
///   it is read can't come back mixed.
/// - Deleting is permanent here, though Dropbox keeps deleted files restorable on its website.
/// - Calls that hit the rate limit wait for `Retry-After` and are retried (see ``DropboxClient``).
public actor DropboxProvider: FileSystemProvider, NativeCopyingProvider {
    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess, .nativeCopy]

    private let oauth: OAuthSession
    private nonisolated let client: DropboxClient

    /// Creates a provider for a saved Dropbox profile. Nothing is sent until the first call.
    public init(profile: ConnectionProfile, context: DropboxConnectionContext) {
        id = profile.providerID
        oauth = OAuthSession(
            configuration: context.oauth, profileID: profile.id, secrets: context.secrets,
            browser: context.browser, http: context.http
        )
        client = DropboxClient(oauth: oauth, endpoints: context.endpoints, tuning: context.tuning, sleep: context.sleep)
    }

    // MARK: Connection

    /// Signs in if needed (showing Dropbox's page) and checks the account answers. Returns `/`.
    public func connect() async throws -> VFSPath {
        if await !oauth.isSignedIn() {
            try await oauth.signIn()
        }
        try await call(.root) { try await $0.rpc("users/get_current_account") }
        return .root
    }

    /// Nothing to close: each call is a separate HTTPS request. The sign-in stays saved.
    public func disconnect() {}

    /// Forgets the saved sign-in (the next call asks to sign in again).
    public func signOut() async throws {
        try await oauth.signOut()
    }

    /// Runs `body` with the client, mapping failures to errors about `path`.
    private nonisolated func call<T>(
        _ path: VFSPath, _ body: (DropboxClient) async throws -> T
    ) async throws -> T {
        do {
            return try await body(client)
        } catch let failure as DropboxFailure {
            throw failure.vfsError(path)
        }
    }

    // MARK: Listing

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.listPages(path) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Reads the listing page by page (`list_folder`, then `list_folder/continue`).
    private nonisolated func listPages(
        _ path: VFSPath, limit: Int? = nil, _ batch: ([FileItem]) -> Void
    ) async throws {
        let argument = DropboxListFolderArg(
            path: DropboxAPI.path(path), limit: limit ?? client.tuning.listLimit
        )
        var page = try await call(path) {
            try await $0.rpc("files/list_folder", argument, as: DropboxListFolderResult.self)
        }
        while true {
            let items = page.entries.compactMap { entry -> FileItem? in
                guard entry.tag != .deleted, let child = try? path.appending(entry.name) else { return nil }
                return entry.item(at: child)
            }
            if !items.isEmpty {
                batch(items)
            }
            guard page.hasMore, limit == nil else { return }
            try Task.checkCancellation()
            let cursor = DropboxCursorArg(cursor: page.cursor)
            page = try await call(path) {
                try await $0.rpc("files/list_folder/continue", cursor, as: DropboxListFolderResult.self)
            }
        }
    }

    public nonisolated func stat(_ path: VFSPath) async throws -> FileItem {
        try await metadata(path)?.item(at: path) ?? FileItem(path: .root, kind: .directory)
    }

    /// The metadata of `path`; `nil` for the root, which Dropbox has none for.
    private nonisolated func metadata(_ path: VFSPath) async throws -> DropboxMetadata? {
        guard !path.isRoot else { return nil }
        let argument = DropboxPathArg(path: DropboxAPI.path(path))
        return try await call(path) {
            try await $0.rpc("files/get_metadata", argument, as: DropboxMetadata.self)
        }
    }

    private nonisolated func existing(_ path: VFSPath) async throws -> FileItem? {
        do {
            return try await stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }

    /// Throws ``VFSError/notFound(_:)`` unless the parent of `path` is a folder.
    private nonisolated func requireParent(of path: VFSPath) async throws {
        guard let parent = path.parent, !parent.isRoot else { return }
        if try await existing(parent)?.kind != .directory {
            throw VFSError.notFound(parent)
        }
    }

    // MARK: Reading and writing

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.download(path, range: range) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private nonisolated func download(
        _ path: VFSPath, range: Range<Int64>?, _ chunk: (Data) -> Void
    ) async throws {
        guard let file = try await metadata(path), file.tag == .file else { throw VFSError.isADirectory(path) }
        let size = file.size ?? 0
        let wanted = range.map { min($0.lowerBound, size) ..< min($0.upperBound, size) } ?? 0 ..< size
        // Pinned to the revision just looked up, so every range comes from the same content.
        let source = file.rev.map { "rev:\($0)" } ?? DropboxAPI.path(path)
        var offset = wanted.lowerBound
        while offset < wanted.upperBound {
            try Task.checkCancellation()
            let end = min(offset + Int64(client.tuning.downloadChunkSize), wanted.upperBound)
            let data = try await call(path) { try await $0.download(source, range: offset ..< end) }
            guard !data.isEmpty else {
                throw DropboxFailure.malformed("empty download").vfsError(path)
            }
            chunk(data)
            offset += Int64(data.count)
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        guard !path.isRoot else { throw VFSError.isADirectory(path) }
        if let existing = try await existing(path) {
            if existing.kind == .directory {
                throw VFSError.isADirectory(path)
            }
            if !options.overwrite {
                throw VFSError.alreadyExists(path)
            }
        }
        try await requireParent(of: path)
        return DropboxFileWriter(client: client, destination: path, options: options)
    }

    // MARK: Changing

    public func makeDirectory(_ path: VFSPath) async throws {
        guard !path.isRoot else { throw VFSError.alreadyExists(path) }
        try await requireParent(of: path)
        let argument = DropboxCreateFolderArg(path: DropboxAPI.path(path))
        try await call(path) { try await $0.rpc("files/create_folder_v2", argument) }
    }

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        _ = try await stat(from)
        // A rename that only changes case finds the item itself at `to`.
        let caseOnly = from.string.lowercased() == to.string.lowercased()
        if !caseOnly, try await existing(to) != nil {
            throw VFSError.alreadyExists(to)
        }
        try await requireParent(of: to)
        try await relocate("files/move_v2", from, to)
    }

    /// `move_v2` or `copy_v2`. Errors about the source are reported for `from`, the rest for `to`.
    private func relocate(_ route: String, _ from: VFSPath, _ to: VFSPath) async throws {
        let argument = DropboxRelocationArg(fromPath: DropboxAPI.path(from), toPath: DropboxAPI.path(to))
        do {
            try await client.rpc(route, argument)
        } catch let failure as DropboxFailure {
            if case let .api(summary) = failure, summary.hasPrefix("from_lookup") {
                throw failure.vfsError(from)
            }
            throw failure.vfsError(to)
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard !path.isRoot else { throw VFSError.unsupported(String(localized: "Delete", bundle: .module)) }
        let item = try await stat(path)
        if item.kind == .directory, !recursive {
            var isEmpty = true
            try await listPages(path, limit: 1) { isEmpty = isEmpty && $0.isEmpty }
            if !isEmpty {
                throw VFSError.directoryNotEmpty(path)
            }
        }
        let argument = DropboxPathArg(path: DropboxAPI.path(path))
        try await call(path) { try await $0.rpc("files/delete_v2", argument) }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }

    // MARK: Copying on the server

    /// Copies a file with `copy_v2`; nothing passes through this Mac.
    ///
    /// `copy_v2` can't replace a file. To overwrite, the copy goes to `.<name>.dpart` first, then
    /// the old file is deleted and the copy renamed: at every moment one complete version exists.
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
        try await requireParent(of: to)
        guard let parent = to.parent else { throw VFSError.alreadyExists(to) }
        let target = replacing == nil ? to : try parent.appending(".\(to.name).dpart")
        if target != to {
            await deleteQuietly(target)
        }
        try Task.checkCancellation()
        // Not abandoned half-way: the server would still make the copy, and nothing would remove it.
        try await ignoringCancellation { try await self.relocate("files/copy_v2", from, target) }
        progress(source.size ?? 0)
        if Task.isCancelled {
            await deleteQuietly(target)
            throw CancellationError()
        }
        guard target != to else { return }
        // Not cancellable from here: between the delete and the rename there is no file at `to`.
        try await ignoringCancellation { try await self.swap(in: target, for: to) }
    }

    /// Deletes the old file at `destination` and renames `copy` there.
    private func swap(in copy: VFSPath, for destination: VFSPath) async throws {
        do {
            try await call(destination) {
                try await $0.rpc("files/delete_v2", DropboxPathArg(path: DropboxAPI.path(destination)))
            }
        } catch {
            // The answer may have been lost after the file went. The copy is dropped only if the old
            // file is certainly still there (if asking fails too, both are kept).
            if try await existing(destination) != nil {
                await deleteQuietly(copy)
                throw error
            }
        }
        // From here the `.dpart` is the only full version: a failed rename leaves it for the user.
        try await relocate("files/move_v2", copy, destination)
    }

    /// Deletes `path` if it is there, even if the current task was cancelled.
    private func deleteQuietly(_ path: VFSPath) async {
        let client = client
        let cleanup = Task {
            try? await client.rpc("files/delete_v2", DropboxPathArg(path: DropboxAPI.path(path)))
        }
        _ = await cleanup.value
    }
}

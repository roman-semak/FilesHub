import Core
import Foundation
import os
import VFS

/// Edits remote files in local apps (M3 step 8): downloads a copy to a cache folder, watches it,
/// and uploads every save. If the file changed on the server since the copy was made, it asks
/// instead of overwriting (CLAUDE.md: never overwrite without a policy).
///
/// It's an `actor`: sessions are changed by watchers, uploads and the UI at the same time.
/// After every `await` an entry is looked up again, since the session may have been stopped meanwhile.
public actor RemoteEditor {
    /// Reports that something in a session's folder changed.
    public typealias ChangeSource = @Sendable (VFSPath) -> AsyncStream<Void>

    /// How the user settled a conflict.
    public enum Resolution: Sendable {
        /// Upload the local copy over the server's newer version.
        case overwriteServer
        /// Replace the local copy with the server's version (the local changes are lost).
        case useServerVersion
    }

    /// What a file looked like at some point: enough to tell whether it changed since.
    struct Stamp: Equatable {
        let size: Int64?
        let modified: Date?

        init(_ item: FileItem) {
            size = item.size
            modified = item.modified
        }
    }

    struct Entry {
        var session: RemoteEditSession
        let remote: any FileSystemProvider
        /// The server version the local copy is based on.
        var remoteStamp: Stamp
        /// The local version that was last downloaded or uploaded.
        var localStamp: Stamp
        var watcher: Task<Void, Never>?
        var pendingCheck: Task<Void, Never>?
        var isUploading = false
        var checkAgain = false
    }

    private static let logger = Logger(subsystem: "app.dualpane", category: "remote-edit")

    let local: any FileSystemProvider
    let root: VFSPath
    private let changes: ChangeSource
    private let debounce: Duration
    var entries: [UUID: Entry] = [:]
    private let continuation: AsyncStream<[RemoteEditSession]>.Continuation

    /// Every change to the sessions, as the full list (oldest first). For one listener: the UI.
    public nonisolated let updates: AsyncStream<[RemoteEditSession]>

    /// - Parameters:
    ///   - local: the local disk, where copies are kept.
    ///   - root: the cache folder for copies, e.g. `~/Library/Caches/app.dualpane/Edit`.
    ///   - debounce: how long a copy must stay unchanged before it's uploaded. Apps often write
    ///     a file in several steps; this waits for the last one.
    ///   - changes: where change notifications come from; by default `local.watch`.
    public init(
        local: any FileSystemProvider,
        root: VFSPath,
        debounce: Duration = .seconds(1),
        changes: ChangeSource? = nil
    ) {
        self.local = local
        self.root = root
        self.debounce = debounce
        self.changes = changes ?? { folder in Self.watchEvents(local, folder) }
        (updates, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        continuation.finish()
    }

    /// The current sessions, oldest first.
    public var sessions: [RemoteEditSession] {
        entries.values.map(\.session).sorted { $0.localPath.string < $1.localPath.string }
    }

    // MARK: Opening and stopping

    /// Downloads `item` and starts watching the copy. Opening a file that already has a session
    /// returns that session (its copy may hold changes).
    public func open(_ item: FileItem, on remote: any FileSystemProvider) async throws -> RemoteEditSession {
        if let existing = entries.values.first(where: {
            $0.session.providerID == remote.id && $0.session.remotePath == item.path
        }) {
            return existing.session
        }
        let id = UUID()
        try await makeDirectories(root)
        let folder = try root.appending(id.uuidString)
        try await local.makeDirectory(folder)
        let localPath = try folder.appending(item.name)
        let entry: Entry
        do {
            let server = try await remote.stat(item.path)
            try await Self.copy(item.path, from: remote, to: localPath, on: local, modified: server.modified)
            entry = try await Entry(
                session: RemoteEditSession(
                    id: id, providerID: remote.id, remotePath: item.path, localPath: localPath,
                    state: .synced(lastUpload: nil)
                ),
                remote: remote,
                remoteStamp: Stamp(server),
                localStamp: Stamp(local.stat(localPath))
            )
        } catch {
            try? await local.delete(folder, recursive: true)
            throw error
        }
        entries[id] = entry
        let changes = changes(folder)
        // The Task inherits the actor, so it may call the actor's methods without `await` hops in between.
        entries[id]?.watcher = Task { [weak self] in
            for await _ in changes {
                await self?.scheduleCheck(id)
            }
        }
        publish()
        Self.logger.info("Editing a remote file in session \(id.uuidString, privacy: .public)")
        return entry.session
    }

    /// Whether the copy has changes the server doesn't have yet.
    public func hasUnuploadedChanges(_ id: UUID) async -> Bool {
        guard let entry = entries[id],
              let current = try? await local.stat(entry.session.localPath) else { return false }
        return Stamp(current) != entry.localStamp
    }

    /// Stops watching and deletes the local copy.
    public func stop(_ id: UUID) async {
        guard let entry = entries.removeValue(forKey: id) else { return }
        entry.watcher?.cancel()
        entry.pendingCheck?.cancel()
        publish()
        if let folder = entry.session.localPath.parent {
            try? await local.delete(folder, recursive: true)
        }
    }

    /// Moves copies left by an earlier run (e.g. after a crash) to the Trash: they may hold
    /// changes that never reached the server, so they aren't deleted outright.
    public func trashLeftovers() async {
        guard let trashing = local as? any TrashingProvider,
              let leftovers = try? await local.listAll(root)
        else { return }
        let active = Set(entries.keys.map(\.uuidString))
        for folder in leftovers where folder.kind == .directory && !active.contains(folder.name) {
            _ = try? await trashing.trash(folder.path)
        }
    }

    // MARK: Watching

    private func scheduleCheck(_ id: UUID) {
        guard entries[id] != nil else { return }
        entries[id]?.pendingCheck?.cancel()
        let debounce = debounce
        entries[id]?.pendingCheck = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            // In a task of its own: the next save (or a flush) cancels a pending check, and must
            // not cancel an upload that is already running.
            await Task { [weak self] in await self?.uploadIfChanged(id) }.value
        }
    }

    /// Uploads the copy if it changed since the last upload (or retries a failed one).
    public func uploadIfChanged(_ id: UUID) async {
        guard let entry = entries[id] else { return }
        if entry.isUploading {
            entries[id]?.checkAgain = true
            return
        }
        // Editors that save by replacing the file make it briefly disappear; the next event retries.
        guard let current = try? await local.stat(entry.session.localPath) else { return }
        if Stamp(current) == entry.localStamp, case .synced = entry.session.state {
            return
        }
        if case .conflict = entry.session.state {
            return
        }
        await upload(id, checkingServer: true)
    }

    /// Uploads the copy now if it has changes (skipping the debounce) and waits until the upload
    /// is done, e.g. before the app quits. Conflicts are left alone: they need the user.
    public func flush(_ id: UUID, timeout: Duration = .seconds(30)) async {
        entries[id]?.pendingCheck?.cancel()
        let deadline = ContinuousClock.now + timeout
        // An upload already running may miss the newest save; wait for it, then check again.
        while entries[id]?.isUploading == true, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await uploadIfChanged(id)
    }

    /// Settles a conflict.
    public func resolve(_ id: UUID, _ resolution: Resolution) async {
        guard entries[id] != nil else { return }
        switch resolution {
        case .overwriteServer:
            await upload(id, checkingServer: false)
        case .useServerVersion:
            await downloadServerVersion(id)
        }
    }

    // MARK: Internals

    func setState(_ state: RemoteEditSession.State, of id: UUID) {
        entries[id]?.session.state = state
        publish()
    }

    func publish() {
        continuation.yield(sessions)
    }

    private func makeDirectories(_ path: VFSPath) async throws {
        if await (try? local.stat(path)) != nil {
            return
        }
        if let parent = path.parent {
            try await makeDirectories(parent)
        }
        do {
            try await local.makeDirectory(path)
        } catch VFSError.alreadyExists {
            // Created meanwhile by another session: fine.
        }
    }

    private static func watchEvents(_ provider: any FileSystemProvider, _ folder: VFSPath) -> AsyncStream<Void> {
        guard let events = provider.watch(folder) else { return AsyncStream { $0.finish() } }
        return AsyncStream { continuation in
            let task = Task {
                for await _ in events {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

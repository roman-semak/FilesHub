import Core
import Foundation
import os
import VFS

/// A read-only virtual folder that lists the results of a search ("Feed to pane", ADR 0017).
///
/// **How results map to real files.** Every listed item keeps its *real* path on ``backing``, the
/// file system that was searched. The folder is flat: ``list(_:)`` of the root returns all results
/// side by side, so a row's name is the file name and its parent folder is simply `path.parent`.
/// Nothing is renamed or re-rooted, so a selection in a results pane already is a list of
/// `(backing, path)` pairs: copy, move, Trash, view and Quick Look use ``backing`` for them (the
/// UI asks the pane for its `operationProvider`), and go through the normal operation engine.
///
/// **Read-only.** ``capabilities`` has no `write`, `move`, `delete` or `makeDirectory`, and those
/// methods throw ``VFSError/unsupported(_:)``. Reads (`stat`, `read`, listing a result folder) are
/// passed through to ``backing``, so a result that vanished since the search reports ``VFSError/notFound(_:)``.
///
/// **Staleness.** The first listing returns the search's snapshot as it is. Later listings (a reload,
/// or the refresh after an operation) check every item with `stat` on ``backing``: items that are
/// gone are dropped for good, and size and date are refreshed.
public final class SearchResultsProvider: FileSystemProvider {
    public let id: ProviderID
    /// Reading may use byte ranges when the searched file system allows it; nothing else is supported.
    public let capabilities: ProviderCapabilities

    /// The file system that was searched. Operations on results run on it.
    public let backing: any FileSystemProvider
    /// The folder that was searched (on ``backing``). A new search from the results pane starts here.
    public let searchedFolder: VFSPath

    /// Items per listing batch.
    private let batchSize: Int
    /// How many `stat` calls run at once when a listing re-checks the results.
    private let verifyConcurrency: Int
    /// `OSAllocatedUnfairLock` is a small lock that protects mutable state in a `Sendable` class
    /// (Swift 6 forbids unprotected mutable properties there). It is held only for quick copies, never across `await`.
    private let state: OSAllocatedUnfairLock<State>

    private struct State {
        var items: [FileItem]
        /// Listings of the root so far; the first one is the unverified snapshot.
        var listings = 0
    }

    /// Creates a folder of `items`, which must be entries of `backing` (duplicates are dropped).
    /// - Parameters:
    ///   - searchedFolder: the folder the search ran in.
    ///   - batchSize: items per `list` batch.
    ///   - verifyConcurrency: parallel `stat` calls when re-checking results (at least 1).
    public init(
        backing: any FileSystemProvider,
        searchedFolder: VFSPath = .root,
        items: [FileItem],
        batchSize: Int = 500,
        verifyConcurrency: Int = 8
    ) {
        id = ProviderID("search-\(UUID().uuidString.prefix(8))")
        capabilities = backing.capabilities.intersection(.randomAccess)
        self.backing = backing
        self.searchedFolder = searchedFolder
        self.batchSize = max(1, batchSize)
        self.verifyConcurrency = max(1, verifyConcurrency)
        var seen = Set<VFSPath>()
        state = OSAllocatedUnfairLock(initialState: State(items: items.filter { seen.insert($0.path).inserted }))
    }

    /// The results as they are now, in the order they were found.
    public var items: [FileItem] {
        state.withLock { $0.items }
    }

    // MARK: FileSystemProvider

    public func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        guard path.isRoot else { return backing.list(path) }
        let batchSize = batchSize
        return AsyncThrowingStream { continuation in
            let task = Task {
                let items = await self.currentItems()
                for start in stride(from: 0, to: items.count, by: batchSize) {
                    if Task.isCancelled {
                        break
                    }
                    continuation.yield(Array(items[start ..< min(start + batchSize, items.count)]))
                }
                continuation.finish()
            }
            // The consumer stopped (the pane navigated away): stop checking files.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        guard !path.isRoot else { return FileItem(path: .root, kind: .directory) }
        return try await backing.stat(path)
    }

    public func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        backing.read(path, range: range)
    }

    public func write(_: VFSPath, options _: WriteOptions) async throws -> any FileWriter {
        throw VFSError.unsupported(String(localized: "write", bundle: .module))
    }

    public func move(_: VFSPath, to _: VFSPath) async throws {
        throw VFSError.unsupported(String(localized: "move", bundle: .module))
    }

    public func delete(_: VFSPath, recursive _: Bool) async throws {
        throw VFSError.unsupported(String(localized: "delete", bundle: .module))
    }

    public func makeDirectory(_: VFSPath) async throws {
        throw VFSError.unsupported(String(localized: "new folder", bundle: .module))
    }

    public func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }

    // MARK: Verifying

    /// The snapshot the first time, afterwards the results that still exist.
    private func currentItems() async -> [FileItem] {
        let (items, isRefresh) = state.withLock { state -> ([FileItem], Bool) in
            defer { state.listings += 1 }
            return (state.items, state.listings > 0)
        }
        guard isRefresh else { return items }
        let checked = await verified(items)
        state.withLock { $0.items = checked }
        return checked
    }

    /// Looks each item up on the backing file system, `verifyConcurrency` at a time.
    private func verified(_ items: [FileItem]) async -> [FileItem] {
        var results = [FileItem?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, FileItem?).self) { group in
            var next = 0
            func startNext() {
                guard next < items.count else { return }
                let index = next
                next += 1
                group.addTask { await (index, self.recheck(items[index])) }
            }
            for _ in 0 ..< verifyConcurrency {
                startNext()
            }
            while let (index, item) = await group.next() {
                results[index] = item
                startNext()
            }
        }
        return results.compactMap(\.self)
    }

    /// The fresh item, `nil` if it is gone. Other errors (offline, no permission) keep the old item,
    /// so a flaky connection doesn't empty the list.
    private func recheck(_ item: FileItem) async -> FileItem? {
        do {
            return try await backing.stat(item.path)
        } catch VFSError.notFound {
            return nil
        } catch {
            return item
        }
    }
}

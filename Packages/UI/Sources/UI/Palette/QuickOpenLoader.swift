import Core
import Features
import VFS

/// An item found by Quick Open, with its path relative to the folder Quick Open started in.
public struct QuickOpenEntry: Hashable, Sendable {
    /// The file or folder.
    public let item: FileItem
    /// Path below the start folder, e.g. `Sources/App/main.swift`.
    public let relativePath: String
    /// Where the name starts in ``relativePath`` (in `Character`s).
    public let nameOffset: Int

    /// Creates an entry for `item` found below `root`.
    public init(item: FileItem, root: VFSPath) {
        self.item = item
        let components = item.path.components.dropFirst(root.components.count)
        relativePath = components.joined(separator: "/")
        nameOffset = relativePath.count - item.name.count
    }
}

/// How far Quick Open looks. Remote file systems get lower limits: every folder is a round trip.
public struct QuickOpenLimits: Hashable, Sendable {
    /// Items listed at most; the walk stops there.
    public var maxEntries: Int
    /// Folder levels below the start folder (1 = its direct children only).
    public var maxDepth: Int
    /// Folder listings in flight at once.
    public var listingConcurrency: Int
    /// Folder names that are not entered (e.g. `node_modules`).
    public var excludedNames: [String]

    /// Creates limits.
    public init(maxEntries: Int, maxDepth: Int, listingConcurrency: Int, excludedNames: [String] = ["node_modules"]) {
        self.maxEntries = max(1, maxEntries)
        self.maxDepth = max(1, maxDepth)
        self.listingConcurrency = max(1, listingConcurrency)
        self.excludedNames = excludedNames
    }

    /// Limits for the local disk.
    public static let local = QuickOpenLimits(maxEntries: 20000, maxDepth: 12, listingConcurrency: 8)
    /// Limits for servers and cloud storage.
    public static let remote = QuickOpenLimits(maxEntries: 3000, maxDepth: 5, listingConcurrency: 2)
}

/// Lists everything below a folder for Quick Open, breadth-first (shallow items first), reusing
/// Search's traversal engine with an empty query, and stops at ``QuickOpenLimits/maxEntries``.
public struct QuickOpenLoader: Sendable {
    /// The limits used.
    public let limits: QuickOpenLimits

    /// Creates a loader.
    public init(limits: QuickOpenLimits) {
        self.limits = limits
    }

    /// Streams entries below `root` in batches. Stopping iteration (or cancelling the consuming
    /// task) stops the walk.
    public func entries(
        in provider: any FileSystemProvider, root: VFSPath, includesHidden: Bool
    ) -> AsyncThrowingStream<[QuickOpenEntry], Error> {
        let limits = limits
        let query = SearchQuery(
            root: root,
            filters: SearchFilters(
                includesHidden: includesHidden, maxDepth: limits.maxDepth, excludedNames: limits.excludedNames
            ),
            allowsIndex: false
        )
        let engine = TraversalSearchEngine(listingConcurrency: limits.listingConcurrency, readConcurrency: 1)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var count = 0
                    for try await hits in engine.search(query, in: provider) {
                        let batch = hits.prefix(limits.maxEntries - count)
                            .map { QuickOpenEntry(item: $0.item, root: root) }
                        count += batch.count
                        continuation.yield(batch)
                        // Leaving the loop drops the engine's stream, which cancels its walk.
                        if count >= limits.maxEntries {
                            break
                        }
                    }
                    try Task.checkCancellation()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

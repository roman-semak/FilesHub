import Foundation
import VFS

/// An engine backed by an index (Spotlight) that covers some providers and some kinds of queries.
public protocol IndexedSearchEngine: SearchEngine {
    /// Whether `provider` is a file system this index covers (the local disk). Also tells the
    /// service whether the provider is local, to choose how hard the fallback traversal may push.
    func covers(_ provider: any FileSystemProvider) -> Bool

    /// `nil` if the index can answer `query`, otherwise why not. May touch the disk: call it off the main actor.
    func unavailability(for query: SearchQuery) async -> IndexFallbackReason?
}

/// Why a search on a covered provider didn't use the index.
public enum IndexFallbackReason: String, Hashable, Sendable {
    /// The user turned the index off for this search.
    case turnedOff
    /// The volume isn't indexed by Spotlight (external, network, or indexing disabled).
    case notIndexed
    /// There is no name or content pattern, only filters.
    case noPattern
    /// Spotlight can't match names by regular expression.
    case regexName
    /// Spotlight can't match `[abc]` character classes in names.
    case characterClass
    /// Spotlight can't search content by regular expression.
    case regexContent
    /// Spotlight doesn't index hidden files.
    case hiddenFiles

    /// One sentence for the search window.
    public var localizedDescription: String {
        switch self {
        case .turnedOff:
            String(localized: "Spotlight is turned off for this search.", bundle: .module)
        case .notIndexed:
            String(localized: "This volume isn’t indexed by Spotlight.", bundle: .module)
        case .noPattern:
            String(localized: "Spotlight needs a name or text to search for.", bundle: .module)
        case .regexName:
            String(localized: "Spotlight can’t match names with regular expressions.", bundle: .module)
        case .characterClass:
            String(localized: "Spotlight can’t match [ ] character ranges in names.", bundle: .module)
        case .regexContent:
            String(localized: "Spotlight can’t search text with regular expressions.", bundle: .module)
        case .hiddenFiles:
            String(localized: "Spotlight doesn’t index hidden files.", bundle: .module)
        }
    }
}

/// A started search: which engine runs it, why the index wasn't used (if it wasn't), and the hits.
public struct SearchRun: Sendable {
    /// The engine producing ``hits``.
    public let engine: SearchEngineKind
    /// Set when the provider has an index but this search runs without it.
    public let fallback: IndexFallbackReason?
    /// The results, in batches.
    public let hits: AsyncThrowingStream<[SearchHit], Error>
}

/// Picks the engine for a search: the index where it can answer, otherwise a traversal tuned for
/// local or remote providers. The app injects the index, so this package never knows which
/// provider is the local disk.
public struct SearchService: Sendable {
    private let index: (any IndexedSearchEngine)?
    private let localTraversal: TraversalSearchEngine
    private let remoteTraversal: TraversalSearchEngine

    /// - Parameters:
    ///   - index: Spotlight for the local disk, or `nil` (tests, or traversal only).
    ///   - localTraversal: the walk used on disks the index covers.
    ///   - remoteTraversal: the walk used everywhere else (gentler on servers).
    public init(
        index: (any IndexedSearchEngine)? = nil,
        localTraversal: TraversalSearchEngine = TraversalSearchEngine(listingConcurrency: 4, readConcurrency: 4),
        remoteTraversal: TraversalSearchEngine = TraversalSearchEngine(listingConcurrency: 2, readConcurrency: 2)
    ) {
        self.index = index
        self.localTraversal = localTraversal
        self.remoteTraversal = remoteTraversal
    }

    /// Chooses an engine and starts the search.
    public func start(_ query: SearchQuery, in provider: any FileSystemProvider) async -> SearchRun {
        guard let index, index.covers(provider) else {
            return SearchRun(engine: .traversal, fallback: nil, hits: remoteTraversal.search(query, in: provider))
        }
        if let reason = await index.unavailability(for: query) {
            return SearchRun(engine: .traversal, fallback: reason, hits: localTraversal.search(query, in: provider))
        }
        return SearchRun(engine: .spotlight, fallback: nil, hits: index.search(query, in: provider))
    }
}

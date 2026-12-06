import Foundation
import VFS

/// Runs a ``SearchQuery`` against a provider and streams the results.
public protocol SearchEngine: Sendable {
    /// Hits in batches, as they are found. The stream finishes when the search is complete and throws
    /// if the root can't be searched. Stopping iteration (or cancelling the consuming task) cancels
    /// the search.
    func search(_ query: SearchQuery, in provider: any FileSystemProvider) -> AsyncThrowingStream<[SearchHit], Error>
}

/// Which engine answered a search; shown in the UI.
public enum SearchEngineKind: String, Hashable, Sendable {
    /// Our own folder-by-folder walk through the provider.
    case traversal
    /// The Spotlight index of a local volume.
    case spotlight

    /// A short name for the UI.
    public var localizedName: String {
        switch self {
        case .traversal: String(localized: "Folder by folder", bundle: .module)
        case .spotlight: String(localized: "Spotlight", bundle: .module)
        }
    }
}

/// Buffers hits and releases them in batches: when ``size`` hits are waiting or ``interval`` has
/// passed. The first hit goes out at once, so the UI shows something early.
struct HitBatcher {
    let size: Int
    let interval: Duration
    private let clock = ContinuousClock()
    private var buffer: [SearchHit] = []
    private var lastFlush: ContinuousClock.Instant

    init(size: Int, interval: Duration) {
        self.size = max(1, size)
        self.interval = interval
        lastFlush = clock.now - interval
    }

    mutating func add(_ hit: SearchHit) {
        buffer.append(hit)
    }

    /// The waiting hits, if a batch is due.
    mutating func takeIfDue() -> [SearchHit]? {
        guard !buffer.isEmpty, buffer.count >= size || clock.now - lastFlush >= interval else { return nil }
        return takeAll()
    }

    /// Every waiting hit, or `nil` if there are none.
    mutating func takeAll() -> [SearchHit]? {
        guard !buffer.isEmpty else { return nil }
        defer { buffer = [] }
        lastFlush = clock.now
        return buffer
    }
}

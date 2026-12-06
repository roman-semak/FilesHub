import Core
import Observation
import os
import VFS

/// Quick Open's state (⌘P): the items listed below the start folder so far, the query and the
/// ranked results.
@MainActor
@Observable
public final class QuickOpenModel: Identifiable {
    /// Where loading is.
    public enum Phase: Equatable, Sendable {
        /// Still listing folders.
        case loading
        /// Every folder within the limits was listed.
        case finished
        /// Stopped at ``QuickOpenLimits/maxEntries``; deeper items are left out.
        case truncated
        /// The start folder couldn't be listed.
        case failed(String)
    }

    /// Results shown at most.
    static let displayLimit = 200
    private static let logger = Logger(subsystem: "app.dualpane", category: "palette")

    /// The text typed in the search field. Changing it re-ranks the results.
    public var query = "" {
        didSet { rank(keepingSelection: false) }
    }

    /// Best matches for ``query``, at most 200.
    public private(set) var results: [QuickOpenResult] = []
    /// Index of the highlighted result.
    public private(set) var selection: Int?
    /// Loading progress.
    public private(set) var phase = Phase.loading
    /// How many items were listed so far.
    public private(set) var entryCount = 0

    /// The file system searched.
    @ObservationIgnored public let provider: any FileSystemProvider
    /// The folder Quick Open started in.
    @ObservationIgnored public let root: VFSPath
    @ObservationIgnored private let loader: QuickOpenLoader
    @ObservationIgnored private let includesHidden: Bool
    @ObservationIgnored private var entries: [QuickOpenEntry] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var rankTask: Task<Void, Never>?

    /// Creates the model. Call ``start()`` to begin listing.
    public init(provider: any FileSystemProvider, root: VFSPath, limits: QuickOpenLimits, includesHidden: Bool) {
        self.provider = provider
        self.root = root
        loader = QuickOpenLoader(limits: limits)
        self.includesHidden = includesHidden
    }

    /// Starts listing the folder tree.
    public func start() {
        loadTask?.cancel()
        let stream = loader.entries(in: provider, root: root, includesHidden: includesHidden)
        let maxEntries = loader.limits.maxEntries
        loadTask = Task { [weak self] in
            do {
                for try await batch in stream {
                    guard let self else { return }
                    entries += batch
                    entryCount = entries.count
                    rank(keepingSelection: true)
                }
                guard let self, !Task.isCancelled else { return }
                phase = entries.count >= maxEntries ? .truncated : .finished
            } catch {
                guard let self, !Task.isCancelled else { return }
                Self.logger.error("Quick Open listing failed: \(error.localizedDescription, privacy: .public)")
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Stops listing and ranking (the panel closed).
    public func cancel() {
        loadTask?.cancel()
        rankTask?.cancel()
        loadTask = nil
        rankTask = nil
    }

    /// Waits until the current listing is done (tests).
    func waitUntilLoaded() async {
        await loadTask?.value
        await rankTask?.value
    }

    /// The highlighted result.
    public var selectedResult: QuickOpenResult? {
        selection.flatMap { results.indices.contains($0) ? results[$0] : nil }
    }

    /// Moves the highlight up (negative) or down, stopping at the ends.
    public func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max((selection ?? -1) + delta, 0), results.count - 1)
    }

    /// Highlights the result at `index`.
    public func select(_ index: Int) {
        if results.indices.contains(index) {
            selection = index
        }
    }

    private func rank(keepingSelection: Bool) {
        rankTask?.cancel()
        let (entries, query) = (entries, query)
        let previous = keepingSelection ? selectedResult?.id : nil
        rankTask = Task { [weak self] in
            let ranked = await QuickOpenRanker.rank(entries, query: query, limit: Self.displayLimit)
            guard let self, !Task.isCancelled else { return }
            results = ranked
            // Keep the highlighted item while more items stream in.
            selection = ranked.isEmpty ? nil : ranked.firstIndex { $0.id == previous } ?? 0
        }
    }
}

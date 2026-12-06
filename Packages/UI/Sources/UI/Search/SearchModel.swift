import Core
import Features
import Foundation
import Observation
import VFS

/// The search window's state: the form, the running search and its results.
///
/// One per window, kept while the window lives, so reopening search (⌥F7 / ⌘F) shows the last
/// results. The search itself runs in the engines' tasks; this class only receives batches.
@MainActor
@Observable
public final class SearchModel {
    /// Where the current search is.
    public enum Phase: Equatable, Sendable {
        /// No search yet (or the location changed).
        case idle
        /// Results are still coming.
        case searching
        /// The search went through everything.
        case finished
        /// The user stopped it.
        case stopped
        /// It failed; the message is localized.
        case failed(String)
    }

    /// The form.
    public var form = SearchForm()
    /// Results so far, in the order they were found.
    public private(set) var hits: [SearchHit] = []
    /// Increases with every new search, so the results table knows to start over.
    public private(set) var runID = 0
    /// Where the current search is.
    public private(set) var phase: Phase = .idle
    /// The engine running the current search, once it is chosen.
    public private(set) var engine: SearchEngineKind?
    /// Why Spotlight wasn't used, if it could have been.
    public private(set) var fallback: IndexFallbackReason?
    /// The folder searched.
    public private(set) var root: VFSPath
    /// The result selected in the table.
    public var selection: VFSPath?
    /// The query of the current (or last) search, as it was when the search started. The form may
    /// have been edited since.
    public private(set) var query: SearchQuery?

    /// The file system searched.
    @ObservationIgnored public private(set) var provider: any FileSystemProvider
    @ObservationIgnored private let service: SearchService
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Creates a model searching `root` on `provider`.
    public init(service: SearchService, provider: any FileSystemProvider, root: VFSPath) {
        self.service = service
        self.provider = provider
        self.root = root
    }

    /// Points the search at another folder (the active pane's), unless a search is running.
    /// Old results are dropped when the location changes; the form is kept.
    public func retarget(provider: any FileSystemProvider, root: VFSPath) {
        guard phase != .searching, provider.id != self.provider.id || root != self.root else { return }
        self.provider = provider
        self.root = root
        hits = []
        selection = nil
        engine = nil
        fallback = nil
        query = nil
        phase = .idle
        runID += 1
    }

    /// Starts a new search with the form's values, stopping the previous one.
    public func start() {
        task?.cancel()
        runID += 1
        let id = runID
        hits = []
        selection = nil
        engine = nil
        fallback = nil
        phase = .searching
        let query = form.query(root: root)
        self.query = query
        let provider = provider
        let service = service
        // The task inherits the main actor: it only appends batches. `service.start` is a
        // nonisolated async function, so choosing the engine (which may touch the disk) runs elsewhere.
        task = Task {
            let run = await service.start(query, in: provider)
            guard id == self.runID else { return }
            self.engine = run.engine
            self.fallback = run.fallback
            do {
                for try await batch in run.hits {
                    guard id == self.runID else { return }
                    self.hits.append(contentsOf: batch)
                }
                if id == self.runID, self.phase == .searching {
                    self.phase = .finished
                }
            } catch {
                guard id == self.runID, !(error is CancellationError), self.phase == .searching else { return }
                self.phase = .failed(Self.message(for: error))
            }
        }
    }

    /// Stops the running search; the results found so far stay.
    public func stop() {
        task?.cancel()
        task = nil
        if phase == .searching {
            phase = .stopped
        }
    }

    /// The hit with the given path.
    public func hit(at path: VFSPath) -> SearchHit? {
        hits.first { $0.id == path }
    }

    private static func message(for error: any Error) -> String {
        let localized = error as? LocalizedError
        return [localized?.errorDescription ?? error.localizedDescription, localized?.failureReason]
            .compactMap(\.self).joined(separator: " ")
    }
}

import Features
import Foundation
import Observation
import Operations

/// The Compare Folders window: compares the two panes' folders, keeps the result tree and the
/// editable sync plan, and runs the sync through the window's operation queue (M5 step A).
@MainActor
@Observable
public final class CompareModel: Identifiable {
    /// What the window is doing.
    public enum Phase: Equatable {
        /// Nothing yet.
        case idle
        /// Walking both trees.
        case comparing(CompareProgress)
        /// A result is shown.
        case compared
        /// The sync runs: `done` of `total` operations finished.
        case syncing(done: Int, total: Int)
        /// The compare failed; the message says why.
        case failed(String)
    }

    /// The left folder.
    public let left: Location
    /// The right folder.
    public let right: Location
    /// How the left folder is shown in the header.
    public let leftTitle: String
    /// How the right folder is shown in the header.
    public let rightTitle: String

    /// Compare options the user edits. Exclude patterns come from ``excludeText``.
    public var options = CompareOptions()
    /// Exclude patterns as typed, e.g. `*.tmp; .git`.
    public var excludeText = ""
    /// What the window is doing.
    public internal(set) var phase: Phase = .idle
    /// The last compare result.
    public private(set) var result: CompareResult?
    /// Rows of the result tree, after the "differences only" filter.
    public private(set) var tree: [CompareEntry] = []
    /// Bumped whenever ``tree`` changes, so the outline view reloads only then.
    public private(set) var treeVersion = 0
    /// Hide entries that are the same on both sides.
    public var showsDifferencesOnly = true {
        didSet { rebuildTree() }
    }

    /// How to sync. Changing it plans again (unchecked steps are reset).
    public var syncMode: SyncMode = .update {
        didSet { replan() }
    }

    /// The source side of update and mirror.
    public var direction: SyncDirection = .leftToRight {
        didSet { replan() }
    }

    /// The dry-run plan for ``syncMode``, editable.
    public internal(set) var plan: SyncPlan?
    /// Bumped whenever ``plan`` changes.
    public internal(set) var planVersion = 0
    /// How the last sync ended, until the next one.
    public internal(set) var syncMessage: String?
    /// The permanent-deletion confirmation is shown.
    public var confirmsPermanentDeletion = false

    @ObservationIgnored let submit: SyncExecutor.Submit
    @ObservationIgnored var task: Task<Void, Never>?

    /// - Parameter submit: runs one sync operation; the window passes its operation queue.
    public init(
        left: Location,
        right: Location,
        leftTitle: String,
        rightTitle: String,
        submit: @escaping SyncExecutor.Submit
    ) {
        self.left = left
        self.right = right
        self.leftTitle = leftTitle
        self.rightTitle = rightTitle
        self.submit = submit
    }

    /// `true` while comparing or syncing.
    public var isBusy: Bool {
        switch phase {
        case .comparing, .syncing: true
        case .idle, .compared, .failed: false
        }
    }

    /// Compares the folders (again), with the current options.
    public func compare() {
        task?.cancel()
        var options = options
        options.excludePatterns = CompareOptions.patterns(from: excludeText)
        phase = .comparing(CompareProgress())
        let (left, right) = (left, right)
        // Progress comes from another thread and hops back to the main actor. It holds the model
        // only while the compare runs (closing the sheet cancels it). A `[weak self]` here would be
        // a captured `var`, which Swift 6 refuses in a closure that runs concurrently.
        let onProgress: @Sendable (CompareProgress) -> Void = { progress in
            Task { @MainActor in self.show(progress) }
        }
        // The task inherits the main actor from this method, so it updates `self` directly;
        // `FolderComparer.compare` is nonisolated and runs off the main thread.
        task = Task { [weak self] in
            do {
                let result = try await FolderComparer(options: options).compare(left, right, progress: onProgress)
                self?.apply(result)
            } catch is CancellationError {
                self?.phase = self?.result == nil ? .idle : .compared
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Stops the running compare or sync.
    public func cancel() {
        task?.cancel()
    }

    private func show(_ progress: CompareProgress) {
        if case .comparing = phase {
            phase = .comparing(progress)
        }
    }

    func apply(_ result: CompareResult) {
        self.result = result
        phase = .compared
        rebuildTree()
        replan()
    }

    private func rebuildTree() {
        let entries = result?.entries ?? []
        tree = showsDifferencesOnly ? Self.differences(entries) : entries
        treeVersion += 1
    }

    /// Entries that differ, with folders keeping only their differing children.
    static func differences(_ entries: [CompareEntry]) -> [CompareEntry] {
        entries.compactMap { entry in
            guard entry.status.isDifference else { return nil }
            guard !entry.children.isEmpty else { return entry }
            return CompareEntry(
                path: entry.path,
                left: entry.left,
                right: entry.right,
                status: entry.status,
                children: differences(entry.children)
            )
        }
    }

    func replan() {
        plan = result.map { SyncPlanner.plan($0, mode: syncMode, direction: direction) }
        planVersion += 1
    }
}

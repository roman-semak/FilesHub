import Core
import Features
import Foundation
import Observation
import os
import VFS

/// State and behaviour of one file pane: current folder, rows, selection, sort, history.
///
/// It is `@MainActor` because SwiftUI and AppKit read it. Slow work happens elsewhere:
/// providers do I/O in their own tasks, and ``RowPipeline`` (an actor) sorts and diffs. This class
/// only awaits results and publishes them, so the main thread never blocks.
///
/// Every navigation bumps `generation`. Results from an older generation (a slow folder the user
/// already left) are dropped when they arrive.
@MainActor
@Observable
public final class PaneViewModel {
    /// Folder being shown.
    public private(set) var path: VFSPath
    /// Rows for the table.
    public private(set) var snapshot = PaneSnapshot.empty
    /// `true` while the folder is still being listed.
    public private(set) var isLoading = false
    /// Why the folder couldn't be shown, if it couldn't.
    public private(set) var error: PaneError?
    /// Back/forward history.
    public private(set) var history = NavigationHistory()
    /// Selected rows.
    public internal(set) var selectedPaths: Set<VFSPath> = []
    /// The row the keyboard acts on (the last selected one).
    public internal(set) var cursor: VFSPath?
    /// Increases when the model, not the user, changes the selection. The table then re-applies it
    /// and scrolls to the cursor.
    public internal(set) var selectionRequest = 0
    /// Subfolders shown expanded in place (tree mode).
    public internal(set) var expandedPaths: Set<VFSPath> = []
    /// `true` while folder sizes are being computed.
    public internal(set) var isCalculatingSizes = false
    /// Increases when the user asks to toggle Quick Look; the table owns the panel and reacts.
    public internal(set) var quickLookRequest = 0
    /// Provider notes on rows (e.g. a Google Drive duplicate name), shown as badges. Usually empty;
    /// always empty for providers without ``ProviderCapabilities/annotations``.
    public internal(set) var annotations: [VFSPath: ItemAnnotation] = [:]
    /// Git status of the folder's repository; `nil` outside a repository or without a ``gitStatusSource``.
    public internal(set) var gitStatus: GitStatusSnapshot?
    /// The name being edited in place, if any (see `PaneViewModel+Rename`).
    public internal(set) var renaming: RenameSession?
    /// An item to put the cursor on as soon as it is listed (a new folder, a renamed file).
    @ObservationIgnored var pendingReveal: VFSPath?

    /// Current sort. Changing it re-sorts in the background.
    public var sortOrder: FileSortOrder {
        didSet {
            if sortOrder != oldValue {
                republish()
            }
        }
    }

    /// Whether hidden files are shown.
    public var showsHidden: Bool {
        didSet {
            if showsHidden != oldValue {
                republish()
            }
        }
    }

    /// How the folder is drawn (list, icons, grid) and at what size. Changes are handed to
    /// ``onViewSettingsChange`` so the app can remember them for the next tab or session.
    public var viewSettings = PaneViewSettings() {
        didSet {
            if viewSettings != oldValue {
                onViewSettingsChange?(viewSettings)
            }
        }
    }

    /// Called when the user changes the view mode or size (the app saves them).
    @ObservationIgnored public var onViewSettingsChange: (@MainActor (PaneViewSettings) -> Void)?

    /// The file system this pane browses.
    @ObservationIgnored public let provider: any FileSystemProvider
    /// Called when the user opens a file (not a folder). The app decides what "open" means.
    @ObservationIgnored public var onOpenFile: (@MainActor (FileItem) -> Void)?
    /// A local file URL Quick Look can show for an item, or `nil` if it can't be previewed.
    /// The app provides it, because only the app knows which providers are local disks.
    @ObservationIgnored public var previewURL: (@MainActor (FileItem) -> URL?)?
    /// Shown before the path for a remote location, e.g. `sftp://roman@example.com`. Never a secret.
    @ObservationIgnored public var locationName: String?
    /// Called when a folder has been listed successfully (used for the sidebar's Recent list).
    @ObservationIgnored public var onDidNavigate: (@MainActor (VFSPath) -> Void)?
    /// Reads Git status for this pane's folders. The app sets it for local panes only.
    @ObservationIgnored public var gitStatusSource: (any GitStatusProviding)?
    /// Asked before a file is opened: returns `true` if it was opened as an archive (browsed like
    /// a folder) instead. The window sets it, because only the window can swap a tab's provider.
    @ObservationIgnored public var onOpenArchive: (@MainActor (PaneViewModel, FileItem) -> Bool)?
    /// Set on panes that browse an archive: going up from the archive's root calls it with this
    /// pane, and the window puts the containing folder back.
    @ObservationIgnored public var onExitRoot: (@MainActor (PaneViewModel) -> Void)?
    /// Set on search-results panes: leaves the results for a real folder. Arguments: this pane, the
    /// folder to show (`nil` = the one the search started from) and the item to put the cursor on.
    /// The window sets it, because only the window can swap a tab's provider.
    @ObservationIgnored public var onLeaveResults: (@MainActor (PaneViewModel, VFSPath?, VFSPath?) -> Void)?

    @ObservationIgnored var pipeline = RowPipeline()
    @ObservationIgnored private var publishedSequence = 0
    @ObservationIgnored var generation = 0
    @ObservationIgnored private(set) var loadTask: Task<Void, Never>?
    @ObservationIgnored var watchTask: Task<Void, Never>?
    @ObservationIgnored var flushTask: Task<Void, Never>?
    @ObservationIgnored var sizeTask: Task<Void, Never>?
    @ObservationIgnored var annotationTask: Task<Void, Never>?
    @ObservationIgnored var gitTask: Task<Void, Never>?
    /// How long to wait after file changes before running `git status` again.
    @ObservationIgnored var gitRefreshDelay: Duration = .milliseconds(400)
    /// Watchers of expanded subfolders.
    @ObservationIgnored var childWatchTasks: [VFSPath: Task<Void, Never>] = [:]
    @ObservationIgnored private(set) var republishTask: Task<Void, Never>?
    /// Partial publish running while a folder is still listing; see `runLoad`.
    @ObservationIgnored private var interimTask: Task<Void, Never>?
    @ObservationIgnored private var interimInFlight = false
    @ObservationIgnored var pendingEvents: Set<ChangeEvent> = []
    @ObservationIgnored let debounce: Duration
    @ObservationIgnored private let publishInterval: Duration

    /// Above this many changes in one debounce window, re-list instead of `stat`ing each path.
    static let maxEventsPerFlush = 1000

    /// - Parameters:
    ///   - debounce: how long to collect file system events before refreshing.
    ///   - publishInterval: how often partial results are shown while a big folder loads.
    public init(
        provider: any FileSystemProvider,
        path: VFSPath,
        sortOrder: FileSortOrder = FileSortOrder(),
        showsHidden: Bool = false,
        debounce: Duration = .milliseconds(150),
        publishInterval: Duration = .milliseconds(100)
    ) {
        self.provider = provider
        self.path = path
        self.sortOrder = sortOrder
        self.showsHidden = showsHidden
        self.debounce = debounce
        self.publishInterval = publishInterval
    }

    // MARK: Lifecycle

    /// Loads the initial folder. Call it once when the pane appears.
    /// - Parameter child: the row to put the cursor on once listed (e.g. the archive just left).
    public func start(selecting child: VFSPath? = nil) {
        guard generation == 0 else { return }
        load(path, selecting: child)
    }

    /// Stops loading and watching. Call it when the pane goes away. Running tasks hold the model,
    /// so it can't stop them from `deinit`.
    public func stop() {
        generation += 1
        cancelTasks()
        isLoading = false
    }

    // MARK: Navigation

    /// Opens `newPath`, recording the current folder in history.
    public func navigate(to newPath: VFSPath, selecting child: VFSPath? = nil) {
        guard newPath != path else { return }
        history.visit(leaving: path)
        load(newPath, selecting: child)
    }

    /// Goes to the parent folder and puts the cursor on the folder we came from.
    public func goUp() {
        guard let parent = path.parent else {
            onExitRoot?(self)
            return
        }
        navigate(to: parent, selecting: path)
    }

    /// History back. With no history left, an archive or a results pane leaves for the folder it came from.
    public func goBack() {
        guard let target = history.goBack(from: path) else {
            // A results pane has no history of its own: "back" returns to the folder before the search.
            // An archive is entered with a fresh history, so back from it means out, as Go Up at its root does.
            onExitRoot?(self)
            return
        }
        load(target, selecting: nil)
    }

    /// History forward.
    public func goForward() {
        guard let target = history.goForward(from: path) else { return }
        load(target, selecting: nil)
    }

    /// Re-lists the folder. After an error it starts over; otherwise it keeps the rows and diffs.
    public func reload() {
        if error != nil || isLoading {
            load(path, selecting: cursor)
        } else {
            let gen = generation
            loadTask = Task { await self.relist(gen) }
        }
    }

    // MARK: Loading

    private func load(_ target: VFSPath, selecting child: VFSPath?) {
        cancelTasks()
        generation += 1
        let gen = generation
        path = target
        error = nil
        isLoading = true
        pipeline = RowPipeline(root: target)
        publishedSequence = 0
        selectedPaths = []
        cursor = nil
        annotations = [:]
        if let root = gitStatus?.root, !target.hasPrefix(root) {
            gitStatus = nil // Within one repository the old status stays until the new one arrives.
        }
        publish(rows: [], diff: .reloadAll)

        let pipeline = pipeline
        loadTask = Task { await self.runLoad(target, gen: gen, pipeline: pipeline, selecting: child) }
        startWatching(target, gen: gen)
    }

    private func runLoad(_ target: VFSPath, gen: Int, pipeline: RowPipeline, selecting child: VFSPath?) async {
        let clock = ContinuousClock()
        var lastPublish: ContinuousClock.Instant?
        // Batches wait here while a partial result is being sorted, so listing never stalls behind sorting.
        var buffer: [FileItem] = []
        do {
            for try await batch in provider.list(target) {
                buffer += batch
                // The first batch is shown immediately, the rest at most every `publishInterval`.
                let due = lastPublish.map { clock.now - $0 >= publishInterval } ?? true
                guard due, !interimInFlight else { continue }
                let ready = buffer
                buffer = []
                lastPublish = clock.now
                startInterimPublish(ready, gen: gen, pipeline: pipeline)
            }
            await interimTask?.value
            guard gen == generation else { return }
            await pipeline.add(buffer)
            await publishRows(gen: gen, pipeline: pipeline)
            guard gen == generation else { return }
            isLoading = false
            refreshAnnotations(gen: gen)
            refreshGitStatus(gen: gen)
            selectAfterLoad(child)
            onDidNavigate?(target)
        } catch {
            guard gen == generation, !(error is CancellationError) else { return }
            isLoading = false
            self.error = PaneError(error)
            Logger.pane.error("Listing failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Adds `batch` and publishes in a separate task, so `runLoad` keeps reading the listing meanwhile.
    /// The task inherits the main actor; only the pipeline's sorting runs elsewhere.
    private func startInterimPublish(_ batch: [FileItem], gen: Int, pipeline: RowPipeline) {
        interimInFlight = true
        interimTask = Task {
            await pipeline.add(batch)
            await self.publishRows(gen: gen, pipeline: pipeline)
            self.interimInFlight = false
        }
    }

    /// Re-lists without clearing the rows, so the table only applies the difference.
    func relist(_ gen: Int) async {
        let pipeline = pipeline
        do {
            let all = try await provider.listAll(path)
            guard gen == generation else { return }
            await pipeline.replaceAll(all)
            await reloadExpandedChildren(gen: gen, pipeline: pipeline)
            await publishRows(gen: gen, pipeline: pipeline)
            refreshGitStatus(gen: gen)
        } catch {
            guard gen == generation, !(error is CancellationError) else { return }
            renaming = nil
            self.error = PaneError(error)
        }
    }

    // MARK: Publishing

    private func republish() {
        let gen = generation
        let pipeline = pipeline
        republishTask = Task { await self.publishRows(gen: gen, pipeline: pipeline) }
    }

    func publishRows(gen: Int, pipeline: RowPipeline) async {
        let result = await pipeline.makeRows(order: sortOrder, showsHidden: showsHidden, expanded: expandedPaths)
        guard gen == generation, result.sequence > publishedSequence else { return }
        // A diff is only valid against the result just before it. If tasks finished out of order, reload.
        let diff = result.sequence == publishedSequence + 1 ? result.diff : .reloadAll
        publishedSequence = result.sequence
        publish(rows: result.rows, diff: diff)
        // While a folder loads, its notes are asked for once at the end (in `runLoad`), not per batch.
        if !isLoading {
            refreshAnnotations(gen: gen)
        }
    }

    private func publish(rows: [FileItem], diff: RowDiff) {
        snapshot = PaneSnapshot(version: snapshot.version + 1, rows: rows, diff: diff)
        endRenameIfItemIsGone()
        revealPendingItem()
    }

    private func selectAfterLoad(_ child: VFSPath?) {
        let target = child.flatMap { wanted in snapshot.rows.first { $0.path == wanted }?.path }
            ?? snapshot.rows.first?.path
        selectedPaths = target.map { [$0] } ?? []
        cursor = target
        selectionRequest += 1
    }

    private func cancelTasks() {
        loadTask?.cancel()
        interimTask?.cancel()
        interimTask = nil
        interimInFlight = false
        sizeTask?.cancel()
        sizeTask = nil
        annotationTask?.cancel()
        annotationTask = nil
        gitTask?.cancel()
        gitTask = nil
        isCalculatingSizes = false
        renaming = nil
        childWatchTasks.values.forEach { $0.cancel() }
        childWatchTasks = [:]
        expandedPaths = []
        watchTask?.cancel()
        flushTask?.cancel()
        loadTask = nil
        watchTask = nil
        flushTask = nil
        pendingEvents = []
    }
}

// MARK: - Tabs

/// Same-file extension: it can still read the private settings it copies.
public extension PaneViewModel {
    /// A new pane on the same provider with the same settings and callbacks, for a new tab.
    /// It doesn't load until ``start()``.
    func makeSibling(at folder: VFSPath? = nil) -> PaneViewModel {
        let sibling = PaneViewModel(
            provider: provider,
            path: folder ?? path,
            sortOrder: sortOrder,
            showsHidden: showsHidden,
            debounce: debounce,
            publishInterval: publishInterval
        )
        sibling.adoptView(of: self)
        sibling.onOpenFile = onOpenFile
        sibling.previewURL = previewURL
        sibling.onDidNavigate = onDidNavigate
        sibling.locationName = locationName
        sibling.gitStatusSource = gitStatusSource
        sibling.onOpenArchive = onOpenArchive
        sibling.onExitRoot = onExitRoot
        sibling.onLeaveResults = onLeaveResults
        return sibling
    }
}

extension Logger {
    static let pane = Logger(subsystem: "app.dualpane", category: "ui.pane")
}

import AppKit
import Core
import SwiftUI
import VFS

/// A file pane drawn as tiles (icons or previews): an AppKit `NSCollectionView` embedded in SwiftUI.
///
/// It takes the same inputs and calls the same callbacks as ``PaneTableView``, so ``PaneView`` can show
/// either. Like the table it is AppKit and not a SwiftUI grid: only the visible tiles exist, which keeps
/// 100k files smooth. Not in tiles: expanding folders in place, editing names in place and sorting by a
/// column header (the list keeps those).
struct PaneIconView: NSViewRepresentable {
    let snapshot: PaneSnapshot
    let selectedPaths: Set<VFSPath>
    let cursor: VFSPath?
    let selectionRequest: Int
    var quickLookRequest = 0
    /// The pane's folder: files dropped on empty space go here.
    var root = VFSPath.root
    var annotations: [VFSPath: ItemAnnotation] = [:]
    var theme = PaneTheme.standard
    let mode: PaneViewMode
    /// The icon or preview size in points.
    let size: Double
    let isActive: Bool
    let accessibilityLabel: String
    let actions: PaneTableActions

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let collectionView = PaneNSCollectionView()
        collectionView.collectionViewLayout = NSCollectionViewFlowLayout()
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.register(PaneIconItem.self, forItemWithIdentifier: PaneIconItem.identifier)
        context.coordinator.attach(collectionView)
        let scrollView = NSScrollView()
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(from: self, in: scrollView)
    }

    /// Data source and delegate, long-lived like the table's coordinator.
    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        private(set) var rows: [FileItem] = []
        private(set) var version = 0
        private(set) var fullReloadCount = 0
        private(set) var incrementalUpdateCount = 0

        weak var collectionView: PaneNSCollectionView?
        var actions = PaneTableActions()
        private(set) var root = VFSPath.root
        var theme = PaneTheme.standard
        private(set) var mode = PaneViewMode.icons
        private(set) var size = PaneViewMode.icons.defaultZoom
        private var lastSelectionRequest = 0
        private var lastQuickLookRequest = 0
        /// Set while the coordinator changes the view itself, so delegate callbacks don't echo back.
        private var isUpdating = false
        /// The item the keyboard acts on: the last one the user selected.
        private(set) var cursorPath: VFSPath?
        private var selectedPaths: Set<VFSPath> = []
        let icons = FileIconCache()
        let thumbnails = ThumbnailCache()

        func attach(_ view: PaneNSCollectionView) {
            collectionView = view
            view.dataSource = self
            view.delegate = self
            view.previewController = self
            view.onCommand = { [weak self] in self?.actions.onCommand($0) }
            view.commandForKey = { [weak self] in self?.actions.keymap.command(keyCode: $0, modifiers: $1) }
            view.onFocus = { [weak self] in self?.actions.onFocus() }
            view.contextMenuEntries = { [weak self] in self?.actions.contextMenu($0) ?? [] }
            view.onSelectionChange = { [weak self] in self?.reportSelection() }
            view.onOpenItem = { [weak self] index in
                guard let self, rows.indices.contains(index) else { return }
                actions.onOpen(rows[index])
            }
            view.registerForDraggedTypes([.fileURL, FilePasteboard.itemType])
            view.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
            view.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        }

        func update(from view: PaneIconView, in scrollView: NSScrollView) {
            actions = view.actions
            guard let collectionView else { return }
            collectionView.setAccessibilityLabel(view.accessibilityLabel)
            root = view.root
            let modeChanged = view.mode != mode
            let layoutChanged = modeChanged || view.size != size
            let themeChanged = view.theme != theme
            mode = view.mode
            size = view.size
            if themeChanged {
                theme = view.theme
                applyTheme(to: scrollView)
            }
            if layoutChanged {
                applyLayout()
            }
            apply(
                view.snapshot, selection: view.selectedPaths, cursor: view.cursor,
                forceReload: modeChanged, to: collectionView
            )
            if layoutChanged || themeChanged {
                refreshVisibleItems()
            }
            if view.selectionRequest != lastSelectionRequest {
                lastSelectionRequest = view.selectionRequest
                select(view.selectedPaths, cursor: view.cursor, scroll: true)
            }
            collectionView.wantsFocus = view.isActive
            collectionView.focusIfNeeded()
            if view.quickLookRequest != lastQuickLookRequest {
                lastQuickLookRequest = view.quickLookRequest
                toggleQuickLook()
            }
        }

        // MARK: Applying snapshots

        private func apply(
            _ snapshot: PaneSnapshot,
            selection: Set<VFSPath>,
            cursor: VFSPath?,
            forceReload: Bool,
            to view: PaneNSCollectionView
        ) {
            guard snapshot.version != version || forceReload else { return }
            // SwiftUI can skip intermediate updates. A diff is only valid against the version just before it.
            let isNextVersion = snapshot.version == version + 1
            version = snapshot.version
            rows = snapshot.rows

            if !forceReload, isNextVersion, case let .incremental(removed, inserted, reloaded) = snapshot.diff {
                isUpdating = true
                if !removed.isEmpty || !inserted.isEmpty {
                    view.performBatchUpdates {
                        view.deleteItems(at: Set(removed.map { IndexPath(item: $0, section: 0) }))
                        view.insertItems(at: Set(inserted.map { IndexPath(item: $0, section: 0) }))
                    }
                }
                if !reloaded.isEmpty {
                    view.reloadItems(at: Set(reloaded.map { IndexPath(item: $0, section: 0) }))
                }
                isUpdating = false
                incrementalUpdateCount += 1
                if view.numberOfItems(inSection: 0) == rows.count {
                    // Removing items may have dropped selected ones. Tell the model after this SwiftUI update.
                    Task { @MainActor [weak self] in self?.reportSelection() }
                    return
                }
                // Defensive: should never happen, but a mismatch would show wrong tiles.
            }
            isUpdating = true
            view.reloadData()
            isUpdating = false
            fullReloadCount += 1
            select(selection, cursor: cursor, scroll: false)
        }

        func select(_ paths: Set<VFSPath>, cursor: VFSPath?, scroll: Bool) {
            guard let collectionView else { return }
            var indexes = Set<IndexPath>()
            var cursorIndex: IndexPath?
            if !paths.isEmpty {
                for (index, row) in rows.enumerated() where paths.contains(row.path) {
                    let path = IndexPath(item: index, section: 0)
                    indexes.insert(path)
                    if row.path == cursor {
                        cursorIndex = path
                    }
                }
            }
            isUpdating = true
            collectionView.selectionIndexPaths = indexes
            isUpdating = false
            selectedPaths = paths
            cursorPath = cursor
            if scroll, let target = cursorIndex ?? indexes.min() {
                collectionView.scrollToItems(at: [target], scrollPosition: .nearestVerticalEdge)
            }
        }

        /// Tells the model what is selected and which item the keyboard is on.
        func reportSelection() {
            guard let collectionView else { return }
            let indexes = collectionView.selectionIndexPaths.map(\.item).filter(rows.indices.contains).sorted()
            let paths = Set(indexes.map { rows[$0].path })
            // The cursor is the newly selected item farthest from the old cursor (the end of a Shift-range).
            let added = indexes.filter { !selectedPaths.contains(rows[$0].path) }
            let oldIndex = cursorPath.flatMap { path in rows.firstIndex { $0.path == path } } ?? 0
            if let newest = added.max(by: { abs($0 - oldIndex) < abs($1 - oldIndex) }) {
                cursorPath = rows[newest].path
            } else if let cursorPath, !paths.contains(cursorPath) {
                self.cursorPath = indexes.last.map { rows[$0].path }
            }
            selectedPaths = paths
            actions.onSelect(paths, paths.isEmpty ? nil : cursorPath)
        }

        // MARK: NSCollectionViewDataSource / Delegate

        func collectionView(_: NSCollectionView, numberOfItemsInSection _: Int) -> Int {
            rows.count
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            itemForRepresentedObjectAt indexPath: IndexPath
        ) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: PaneIconItem.identifier, for: indexPath)
            if let tile = item as? PaneIconItem, rows.indices.contains(indexPath.item) {
                configure(tile, with: rows[indexPath.item])
            }
            return item
        }

        func collectionView(_: NSCollectionView, didSelectItemsAt _: Set<IndexPath>) {
            guard !isUpdating else { return }
            reportSelection()
            refreshQuickLook()
        }

        func collectionView(_: NSCollectionView, didDeselectItemsAt _: Set<IndexPath>) {
            guard !isUpdating else { return }
            reportSelection()
            refreshQuickLook()
        }
    }
}

import AppKit
import Core
import Features
import SwiftUI
import VFS

/// Callbacks from the table to the pane model.
struct PaneTableActions {
    var onSelect: @MainActor (Set<VFSPath>, VFSPath?) -> Void = { _, _ in }
    var onOpen: @MainActor (FileItem) -> Void = { _ in }
    var onSort: @MainActor (FileSortOrder) -> Void = { _ in }
    var onCommand: @MainActor (KeymapCommand) -> Void = { _ in }
    /// The active keymap, which turns key presses into commands.
    var keymap = Keymap.standard
    var onFocus: @MainActor () -> Void = {}
    var previewURL: @MainActor (FileItem) -> URL? = { _ in nil }
    var onToggleExpanded: @MainActor (VFSPath) -> Void = { _ in }
    /// Editing a name ended: the typed name, or `nil` if cancelled.
    var onRename: @MainActor (RenameSession, String?) -> Void = { _, _ in }
    /// The pane's provider, to tag dragged items.
    var providerID = ProviderID("none")
    /// Items were dropped into a folder. Returns whether an operation was started.
    var onDrop: @MainActor (FilePasteboard.Content, VFSPath, DropDecision) -> Bool = { _, _, _ in false }
}

/// A file pane's table: an AppKit `NSTableView` embedded in SwiftUI.
///
/// SwiftUI `List`/`Table` can't handle 100k rows smoothly. `NSTableView` only creates views for
/// visible rows and recycles them. `NSViewRepresentable` is the bridge: SwiftUI calls `makeNSView`
/// once and `updateNSView` on every change. The `Coordinator` is a long-lived object that acts as
/// data source and delegate (the classic AppKit pattern), because SwiftUI view structs are
/// recreated constantly.
struct PaneTableView: NSViewRepresentable {
    let snapshot: PaneSnapshot
    let selectedPaths: Set<VFSPath>
    let cursor: VFSPath?
    let selectionRequest: Int
    var quickLookRequest = 0
    /// The name being edited in place (see `PaneTableView+Rename.swift`).
    var renaming: RenameSession?
    /// The pane's folder; tree depth is measured from it.
    var root = VFSPath.root
    /// Rows are search results from many folders: no indentation or disclosure triangles, and a
    /// tooltip with each row's folder.
    var isFlat = false
    var expandedPaths: Set<VFSPath> = []
    /// Provider notes shown as badges in the Name column.
    var annotations: [VFSPath: ItemAnnotation] = [:]
    /// Git status of the folder's repository; `nil` hides the Git column.
    var gitStatus: GitStatusSnapshot?
    /// Colors, font and row height (see `PaneTableView+Theme.swift`).
    var theme = PaneTheme.standard
    let sortOrder: FileSortOrder
    let isActive: Bool
    let accessibilityLabel: String
    let actions: PaneTableActions

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = Coordinator.makeTableView()
        context.coordinator.attach(tableView)
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        tableView.trackWidth(of: scrollView.contentView)
        return scrollView
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.update(from: self)
    }

    /// Data source and delegate. `@MainActor` because AppKit only calls it on the main thread.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private(set) var rows: [FileItem] = []
        private(set) var version = 0
        /// Counters let tests assert that small changes don't cause full reloads.
        private(set) var fullReloadCount = 0
        private(set) var incrementalUpdateCount = 0

        weak var tableView: PaneNSTableView?
        /// The field over the name being edited; see `PaneTableView+Rename.swift`.
        var renameField: RenameField?
        var actions = PaneTableActions()
        private var lastQuickLookRequest = 0
        private(set) var root = VFSPath.root
        private(set) var isFlat = false
        private var expandedPaths: Set<VFSPath> = []
        /// See ``PaneTableView/annotations``; updated in `PaneTableView+Cells.swift`.
        var annotations: [VFSPath: ItemAnnotation] = [:]
        /// See ``PaneTableView/gitStatus``; updated in `PaneTableView+Git.swift`.
        var gitStatus: GitStatusSnapshot?
        /// See ``PaneTableView/theme``; updated in `PaneTableView+Theme.swift`.
        var theme = PaneTheme.standard
        /// Counts theme changes applied (tests check they never reload all rows).
        var themeUpdateCount = 0
        private var sortOrder: FileSortOrder?
        private var lastSelectionRequest = 0
        /// Set while the coordinator changes the table itself, so delegate callbacks don't echo back.
        private var isUpdating = false
        private let icons = FileIconCache()

        static func makeTableView() -> PaneNSTableView {
            let tableView = PaneNSTableView()
            tableView.style = .fullWidth
            tableView.rowHeight = PaneTheme.standard.rowHeight
            tableView.usesAlternatingRowBackgroundColors = true
            tableView.allowsMultipleSelection = true
            tableView.allowsTypeSelect = true
            // Spare width goes to the Name column only, so Size and Modified keep their widths (Finder behaviour).
            tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            for column in PaneColumn.allCases {
                let tableColumn = NSTableColumn(identifier: column.identifier)
                tableColumn.title = column.title
                tableColumn.width = column.initialWidth
                tableColumn.minWidth = column.minWidth
                tableColumn.resizingMask = column == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
                tableColumn.headerCell.alignment = column.alignment
                tableColumn.sortDescriptorPrototype = column.sortKey.map {
                    NSSortDescriptor(key: $0.rawValue, ascending: true)
                }
                // Shown once the pane reports a Git repository (see PaneTableView+Git.swift).
                tableColumn.isHidden = column == .git
                tableView.addTableColumn(tableColumn)
            }
            return tableView
        }

        func attach(_ tableView: PaneNSTableView) {
            self.tableView = tableView
            tableView.dataSource = self
            tableView.delegate = self
            tableView.target = self
            tableView.doubleAction = #selector(doubleClicked(_:))
            tableView.onCommand = { [weak self] in self?.actions.onCommand($0) }
            tableView.commandForKey = { [weak self] in self?.actions.keymap.command(keyCode: $0, modifiers: $1) }
            tableView.onFocus = { [weak self] in self?.actions.onFocus() }
            tableView.previewController = self
            tableView.registerForDraggedTypes([.fileURL, FilePasteboard.itemType])
            // Inside the app: copy or move. To other apps (Finder) as well, so they can move files.
            tableView.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
            tableView.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        }

        func update(from view: PaneTableView) {
            actions = view.actions
            guard let tableView else { return }
            tableView.setAccessibilityLabel(view.accessibilityLabel)
            root = view.root
            isFlat = view.isFlat
            let toggled = expandedPaths.symmetricDifference(view.expandedPaths)
            expandedPaths = view.expandedPaths
            apply(view.snapshot, selection: view.selectedPaths, cursor: view.cursor, to: tableView)
            if !toggled.isEmpty {
                // Rows themselves may not change (e.g. an empty folder), but their triangles do.
                let affected = IndexSet(rows.indices.filter { toggled.contains(rows[$0].path) })
                tableView.reloadData(forRowIndexes: affected, columnIndexes: [0])
            }
            applyAnnotations(view.annotations, to: tableView)
            applyGitStatus(view.gitStatus, to: tableView)
            applyTheme(view.theme, to: tableView)

            if view.selectionRequest != lastSelectionRequest {
                lastSelectionRequest = view.selectionRequest
                select(view.selectedPaths, cursor: view.cursor, in: tableView, scroll: true)
            }
            if view.sortOrder != sortOrder {
                sortOrder = view.sortOrder
                isUpdating = true
                tableView.sortDescriptors = [
                    NSSortDescriptor(key: view.sortOrder.key.rawValue, ascending: view.sortOrder.ascending),
                ]
                isUpdating = false
            }
            // Before focusing: a field that must go is removed, a new one keeps the keyboard.
            syncRename(view.renaming, in: tableView)
            tableView.wantsFocus = view.isActive
            tableView.focusIfNeeded()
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
            to tableView: PaneNSTableView
        ) {
            guard snapshot.version != version else { return }
            // SwiftUI can skip intermediate updates. A diff is only valid against the version just before it.
            let isNextVersion = snapshot.version == version + 1
            version = snapshot.version
            rows = snapshot.rows

            if isNextVersion, case let .incremental(removed, inserted, reloaded) = snapshot.diff {
                isUpdating = true
                if !removed.isEmpty || !inserted.isEmpty {
                    tableView.beginUpdates()
                    tableView.removeRows(at: removed, withAnimation: [])
                    tableView.insertRows(at: inserted, withAnimation: [])
                    tableView.endUpdates()
                }
                if !reloaded.isEmpty {
                    tableView.reloadData(
                        forRowIndexes: reloaded,
                        columnIndexes: IndexSet(integersIn: 0 ..< tableView.numberOfColumns)
                    )
                }
                isUpdating = false
                incrementalUpdateCount += 1
                if tableView.numberOfRows == rows.count {
                    // Removing rows may have dropped selected ones. Tell the model after this SwiftUI update.
                    Task { @MainActor [weak self] in self?.reportSelection() }
                    return
                }
                // Defensive: should never happen, but a mismatch would show wrong rows.
            }
            isUpdating = true
            tableView.reloadData()
            isUpdating = false
            fullReloadCount += 1
            select(selection, cursor: cursor, in: tableView, scroll: false)
        }

        private func select(_ paths: Set<VFSPath>, cursor: VFSPath?, in tableView: NSTableView, scroll: Bool) {
            var indexes = IndexSet()
            var cursorRow: Int?
            if !paths.isEmpty {
                for (index, row) in rows.enumerated() where paths.contains(row.path) {
                    indexes.insert(index)
                    if row.path == cursor {
                        cursorRow = index
                    }
                }
            }
            isUpdating = true
            tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            // NSTableView's `selectedRow` (our cursor) is the most recently selected row: select it last.
            if let cursorRow {
                tableView.selectRowIndexes([cursorRow], byExtendingSelection: true)
            }
            isUpdating = false
            if scroll, let row = cursorRow ?? indexes.first {
                tableView.scrollRowToVisible(row)
            }
        }

        private func reportSelection() {
            guard let tableView else { return }
            let paths = Set(tableView.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].path : nil })
            let row = tableView.selectedRow
            actions.onSelect(paths, rows.indices.contains(row) ? rows[row].path : nil)
        }

        // MARK: NSTableViewDataSource / Delegate

        func numberOfRows(in _: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = PaneColumn(rawValue: tableColumn.identifier.rawValue),
                  rows.indices.contains(row)
            else { return nil }
            let item = rows[row]
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? PaneTextCell
                ?? Self.makeCell(for: column)
            configure(cell, column: column, item: item)
            if let nameCell = cell as? PaneNameCell {
                nameCell.imageView?.image = icons.icon(for: item)
                nameCell.configure(
                    depth: depth(of: item),
                    isFolder: item.kind == .directory && !isFlat,
                    isExpanded: expandedPaths.contains(item.path)
                )
                // Result rows come from many folders: the tooltip says which one. Cells are recycled, so reset it.
                nameCell.toolTip = isFlat ? item.path.parent?.string : nil
                let path = item.path
                nameCell.onToggle = { [weak self] in self?.actions.onToggleExpanded(path) }
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow _: Int) -> NSTableRowView? {
            // Row views are recycled like cells: ask the table for a spare one before making one.
            let rowView = tableView.makeView(withIdentifier: PaneRowView.reuseIdentifier, owner: self) as? PaneRowView
                ?? PaneRowView()
            rowView.identifier = PaneRowView.reuseIdentifier
            rowView.theme = theme
            return rowView
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            (rowView as? PaneRowView)?.isCursor = row == tableView.selectedRow
        }

        func tableViewSelectionDidChange(_: Notification) {
            refreshCursorRows()
            refreshQuickLook()
            guard !isUpdating else { return }
            reportSelection()
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange _: [NSSortDescriptor]) {
            guard !isUpdating, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key.flatMap(SortKey.init(rawValue:))
            else { return }
            var order = sortOrder ?? FileSortOrder()
            order.key = key
            order.ascending = descriptor.ascending
            sortOrder = order
            actions.onSort(order)
        }

        func tableView(_: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            guard tableColumn?.identifier == PaneColumn.name.identifier, rows.indices.contains(row) else { return nil }
            return rows[row].name
        }

        @objc private func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard rows.indices.contains(row) else { return }
            actions.onOpen(rows[row])
        }

        // Cells (texts, badges, Git letters, cell creation): PaneTableView+Cells.swift, +Git.swift
    }
}

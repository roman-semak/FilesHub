import AppKit
import Core
import SwiftUI

/// Callbacks from the table to the pane model.
struct PaneTableActions {
    var onSelect: @MainActor (Set<VFSPath>, VFSPath?) -> Void = { _, _ in }
    var onOpen: @MainActor (FileItem) -> Void = { _ in }
    var onSort: @MainActor (FileSortOrder) -> Void = { _ in }
    var onCommand: @MainActor (PaneCommand) -> Void = { _ in }
    var onFocus: @MainActor () -> Void = {}
    var previewURL: @MainActor (FileItem) -> URL? = { _ in nil }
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
        var actions = PaneTableActions()
        private var lastQuickLookRequest = 0
        private var sortOrder: FileSortOrder?
        private var lastSelectionRequest = 0
        /// Set while the coordinator changes the table itself, so delegate callbacks don't echo back.
        private var isUpdating = false
        private let icons = FileIconCache()

        static func makeTableView() -> PaneNSTableView {
            let tableView = PaneNSTableView()
            tableView.style = .fullWidth
            tableView.rowHeight = 20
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
                tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.sortKey.rawValue, ascending: true)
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
            tableView.onFocus = { [weak self] in self?.actions.onFocus() }
            tableView.previewController = self
        }

        func update(from view: PaneTableView) {
            actions = view.actions
            guard let tableView else { return }
            tableView.setAccessibilityLabel(view.accessibilityLabel)
            apply(view.snapshot, selection: view.selectedPaths, cursor: view.cursor, to: tableView)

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
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? NSTableCellView
                ?? Self.makeCell(for: column)
            cell.textField?.stringValue = Self.text(for: item, column: column)
            if column == .name {
                cell.imageView?.image = icons.icon(for: item)
            }
            return cell
        }

        func tableViewSelectionDidChange(_: Notification) {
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

        // MARK: Cells

        static func text(for item: FileItem, column: PaneColumn) -> String {
            switch column {
            case .name: item.name
            case .size: item.size?.formatted(.byteCount(style: .file)) ?? "—"
            case .modified: item.modified?.formatted(date: .numeric, time: .shortened) ?? "—"
            }
        }

        /// Creates a reusable cell. `makeView(withIdentifier:)` returns recycled cells after the first screenful.
        private static func makeCell(for column: PaneColumn) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = column.identifier
            let textField = NSTextField(labelWithString: "")
            textField.lineBreakMode = .byTruncatingMiddle
            textField.alignment = column.alignment
            if column != .name {
                textField.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                textField.textColor = .secondaryLabelColor
            }
            textField.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(textField)
            cell.textField = textField

            var constraints = [
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ]
            if column == .name {
                let imageView = NSImageView()
                imageView.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(imageView)
                cell.imageView = imageView
                constraints += [
                    imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    imageView.widthAnchor.constraint(equalToConstant: 16),
                    imageView.heightAnchor.constraint(equalToConstant: 16),
                    textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                ]
            } else {
                constraints.append(textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4))
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }
    }
}

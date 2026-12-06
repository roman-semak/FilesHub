import AppKit
import Core
import Features
import SwiftUI

/// Search results in an AppKit table (a search can find 100k items; SwiftUI `Table` doesn't scale).
///
/// Results only ever grow during a search, so updates are appends: new rows are inserted at the end
/// instead of reloading the table. A new search (new `runID`) reloads once.
struct SearchResultsTable: NSViewRepresentable {
    let hits: [SearchHit]
    let runID: Int
    let root: VFSPath
    let selection: VFSPath?
    let onSelect: @MainActor (VFSPath?) -> Void
    let onReveal: @MainActor (SearchHit) -> Void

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
        return scrollView
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.update(from: self)
    }

    enum Column: String, CaseIterable {
        case name, folder, size, modified, match

        var title: String {
            switch self {
            case .name: String(localized: "Name", bundle: .module)
            case .folder: String(localized: "Folder", bundle: .module)
            case .size: String(localized: "Size", bundle: .module)
            case .modified: String(localized: "Modified", bundle: .module)
            case .match: String(localized: "Match", bundle: .module)
            }
        }

        var width: CGFloat {
            switch self {
            case .name: 180
            case .folder: 160
            case .size: 70
            case .modified: 120
            case .match: 240
            }
        }
    }

    /// Data source and delegate; AppKit calls it on the main thread only.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private(set) var rows: [SearchHit] = []
        private var runID = -1
        private var root = VFSPath.root
        private var onSelect: @MainActor (VFSPath?) -> Void = { _ in }
        private var onReveal: @MainActor (SearchHit) -> Void = { _ in }
        private var isUpdating = false
        weak var tableView: SearchResultsNSTableView?

        static func makeTableView() -> SearchResultsNSTableView {
            let tableView = SearchResultsNSTableView()
            tableView.style = .fullWidth
            tableView.rowHeight = 20
            tableView.usesAlternatingRowBackgroundColors = true
            tableView.allowsMultipleSelection = false
            tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            for column in Column.allCases {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
                tableColumn.title = column.title
                tableColumn.width = column.width
                tableColumn.minWidth = 50
                tableView.addTableColumn(tableColumn)
            }
            tableView.setAccessibilityLabel(String(localized: "Search results", bundle: .module))
            return tableView
        }

        func attach(_ tableView: SearchResultsNSTableView) {
            self.tableView = tableView
            tableView.dataSource = self
            tableView.delegate = self
            tableView.target = self
            tableView.doubleAction = #selector(doubleClicked(_:))
            tableView.onActivate = { [weak self] in self?.revealSelected() }
        }

        func update(from view: SearchResultsTable) {
            onSelect = view.onSelect
            onReveal = view.onReveal
            root = view.root
            guard let tableView else { return }
            isUpdating = true
            defer { isUpdating = false }
            if view.runID != runID || view.hits.count < rows.count {
                runID = view.runID
                rows = view.hits
                tableView.reloadData()
            } else if view.hits.count > rows.count {
                let added = IndexSet(integersIn: rows.count ..< view.hits.count)
                rows = view.hits
                tableView.insertRows(at: added, withAnimation: [])
            }
            let wanted = view.selection.flatMap { path in rows.firstIndex { $0.id == path } }
            if wanted != (tableView.selectedRow >= 0 ? tableView.selectedRow : nil) {
                if let wanted {
                    tableView.selectRowIndexes([wanted], byExtendingSelection: false)
                } else {
                    tableView.deselectAll(nil)
                }
            }
        }

        func numberOfRows(in _: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let identifier = tableColumn?.identifier, let column = Column(rawValue: identifier.rawValue),
                  rows.indices.contains(row)
            else { return nil }
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
                ?? SearchResultCell.make(identifier: identifier, withIcon: column == .name)
            let hit = rows[row]
            cell.textField?.stringValue = text(for: column, hit: hit)
            cell.textField?.alignment = column == .size ? .right : .natural
            if column == .name {
                cell.imageView?.image = NSImage(
                    systemSymbolName: hit.item.kind == .directory ? "folder" : "doc", accessibilityDescription: nil
                )
            }
            return cell
        }

        func tableViewSelectionDidChange(_: Notification) {
            guard !isUpdating, let tableView else { return }
            let row = tableView.selectedRow
            onSelect(rows.indices.contains(row) ? rows[row].id : nil)
        }

        @objc private func doubleClicked(_: Any?) {
            guard let tableView, tableView.clickedRow >= 0 else { return }
            revealSelected()
        }

        private func revealSelected() {
            guard let tableView, rows.indices.contains(tableView.selectedRow) else { return }
            onReveal(rows[tableView.selectedRow])
        }

        private func text(for column: Column, hit: SearchHit) -> String {
            switch column {
            case .name: hit.item.name
            case .folder: Self.folder(of: hit.item.path, below: root)
            case .size: hit.item.size?.formatted(.byteCount(style: .file)) ?? "—"
            case .modified: hit.item.modified?.formatted(date: .numeric, time: .shortened) ?? "—"
            case .match: hit.content.map { "\($0.lineNumber): \($0.preview)" } ?? ""
            }
        }

        /// The item's folder relative to the search root, e.g. `docs/deep`; `.` for the root itself.
        static func folder(of path: VFSPath, below root: VFSPath) -> String {
            guard let parent = path.parent, parent.hasPrefix(root) else { return path.parent?.string ?? "/" }
            let relative = parent.components.dropFirst(root.components.count)
            return relative.isEmpty ? "." : relative.joined(separator: "/")
        }
    }
}

/// The table: Return (or Enter) reveals the selected result, like double-click.
final class SearchResultsNSTableView: NSTableView {
    var onActivate: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // 36 = Return, 76 = keypad Enter (hardware key codes, independent of the keyboard layout).
        if event.keyCode == 36 || event.keyCode == 76 {
            onActivate?()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A text cell with an optional icon, built in code (there is no nib).
enum SearchResultCell {
    @MainActor
    static func make(identifier: NSUserInterfaceItemIdentifier, withIcon: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        var constraints = [
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ]
        if withIcon {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            constraints += [
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 4),
            ]
        } else {
            constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }
}

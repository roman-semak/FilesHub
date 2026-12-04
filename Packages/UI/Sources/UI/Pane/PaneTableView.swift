import AppKit
import Core
import SwiftUI

/// A file pane: an AppKit `NSTableView` embedded in SwiftUI.
///
/// SwiftUI `List`/`Table` cannot handle 100k rows smoothly. `NSTableView` only creates views for
/// the rows on screen and recycles them. `NSViewRepresentable` is the bridge: SwiftUI calls
/// `makeNSView` once and `updateNSView` whenever `items` change. The `Coordinator` is a
/// long-lived object that acts as the table's data source and delegate (the classic AppKit
/// pattern), because SwiftUI view structs are recreated constantly.
public struct PaneTableView: NSViewRepresentable {
    /// Entries to display, already sorted.
    public let items: [FileItem]

    /// Creates a pane showing `items`.
    public init(items: [FileItem]) {
        self.items = items
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(items: items)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .fullWidth
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.setAccessibilityLabel(String(localized: "Files", bundle: .module))
        for column in PaneColumn.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = column.title
            tableColumn.width = column.initialWidth
            tableView.addTableColumn(tableColumn)
        }
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(items: items, tableView: scrollView.documentView as? NSTableView)
    }

    /// Data source and delegate of the table. `@MainActor` because AppKit calls it on the main thread only.
    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private(set) var items: [FileItem]

        init(items: [FileItem]) {
            self.items = items
        }

        func update(items newItems: [FileItem], tableView: NSTableView?) {
            guard newItems != items else { return }
            items = newItems
            // M1: replace with a diff and insertRows/removeRows/reloadData(forRowIndexes:).
            // A full reload on every FSEvents tick is banned by CLAUDE.md (performance budget).
            tableView?.reloadData()
        }

        public func numberOfRows(in _: NSTableView) -> Int {
            items.count
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = PaneColumn(rawValue: tableColumn.identifier.rawValue),
                  items.indices.contains(row)
            else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? NSTableCellView
                ?? Self.makeCell(identifier: tableColumn.identifier)
            cell.textField?.stringValue = Self.text(for: items[row], column: column)
            return cell
        }

        static func text(for item: FileItem, column: PaneColumn) -> String {
            switch column {
            case .name: item.name
            case .size: item.size?.formatted(.byteCount(style: .file)) ?? "—"
            case .modified: item.modified?.formatted(date: .numeric, time: .shortened) ?? "—"
            }
        }

        /// Creates a reusable cell. `makeView(withIdentifier:)` returns recycled cells after the first screenful.
        private static func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let textField = NSTextField(labelWithString: "")
            textField.lineBreakMode = .byTruncatingMiddle
            textField.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(textField)
            cell.textField = textField
            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }
}

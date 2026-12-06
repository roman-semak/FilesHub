import AppKit
import Features
import SwiftUI

/// The preview of the Batch Rename sheet: old name, new name, status. An AppKit `NSTableView`
/// (CLAUDE.md: never SwiftUI `List`/`Table` for file lists, a batch can be a whole 100k folder).
struct BatchRenamePreviewTable: NSViewRepresentable {
    let rows: [RenameRow]

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.style = .inset
        table.setAccessibilityLabel(String(localized: "Rename preview", bundle: .module))
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.rows != rows else { return }
        context.coordinator.rows = rows
        // A whole new preview: every row may have changed, so a full reload is the right update.
        (scroll.documentView as? NSTableView)?.reloadData()
    }

    enum Column: String, CaseIterable {
        case old, new, status

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }

        var title: String {
            switch self {
            case .old: String(localized: "Current Name", bundle: .module)
            case .new: String(localized: "New Name", bundle: .module)
            case .status: String(localized: "Status", bundle: .module)
            }
        }

        var width: CGFloat {
            self == .status ? 200 : 230
        }
    }

    /// Data source and delegate. Plain cells with one text field each, reused by identifier.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [RenameRow] = []

        func numberOfRows(in _: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let kind = Column(rawValue: column.identifier.rawValue), rows.indices.contains(row)
            else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTextField
                ?? Self.makeCell(column.identifier)
            let item = rows[row]
            switch kind {
            case .old:
                cell.stringValue = item.item.name
                cell.textColor = .labelColor
            case .new:
                cell.stringValue = item.newName
                cell.textColor = item.isBlocked ? .systemRed : (item.isChanged ? .labelColor : .secondaryLabelColor)
            case .status:
                cell.stringValue = item.issues.map(\.message).joined(separator: " ")
                cell.textColor = item.isBlocked ? .systemRed : .secondaryLabelColor
            }
            return cell
        }

        /// The row as one sentence for VoiceOver: "a.txt, b.txt, Unchanged".
        func tableView(_: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = NSTableRowView()
            if rows.indices.contains(row) {
                let item = rows[row]
                let status = item.issues.map(\.message).joined(separator: " ")
                view.setAccessibilityLabel(
                    String(localized: "\(item.item.name) to \(item.newName). \(status)", bundle: .module)
                )
            }
            return view
        }

        private static func makeCell(_ identifier: NSUserInterfaceItemIdentifier) -> NSTextField {
            let field = NSTextField(labelWithString: "")
            field.identifier = identifier
            field.lineBreakMode = .byTruncatingMiddle
            return field
        }
    }
}

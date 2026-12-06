import AppKit
import Features
import SwiftUI

/// The compare result tree: an AppKit `NSOutlineView`, because a compare of big trees can have
/// tens of thousands of rows (CLAUDE.md: never SwiftUI `List` for file listings).
struct CompareOutlineView: NSViewRepresentable {
    let entries: [CompareEntry]
    /// Changes whenever `entries` change; the outline reloads only then.
    let version: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        outline.style = .fullWidth
        outline.rowHeight = 20
        outline.usesAlternatingRowBackgroundColors = true
        outline.allowsMultipleSelection = true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.setAccessibilityLabel(String(localized: "Compare result", bundle: .module))
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = column.title
            tableColumn.width = column.width
            outline.addTableColumn(tableColumn)
            if column == .name {
                outline.outlineTableColumn = tableColumn
            }
        }
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        context.coordinator.outline = outline
        let scrollView = NSScrollView()
        scrollView.documentView = outline
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.update(entries, version: version)
    }

    enum Column: String, CaseIterable {
        case name, leftSize, leftDate, status, rightDate, rightSize

        var title: String {
            switch self {
            case .name: String(localized: "Name", bundle: .module)
            case .leftSize: String(localized: "Left size", bundle: .module)
            case .leftDate: String(localized: "Left modified", bundle: .module)
            case .status: String(localized: "Status", bundle: .module)
            case .rightDate: String(localized: "Right modified", bundle: .module)
            case .rightSize: String(localized: "Right size", bundle: .module)
            }
        }

        var width: CGFloat {
            switch self {
            case .name: 280
            case .leftSize, .rightSize: 80
            case .leftDate, .rightDate: 140
            case .status: 130
            }
        }
    }

    /// `NSOutlineView` identifies rows by object identity, so entries are wrapped in a class.
    final class Node: NSObject {
        let entry: CompareEntry
        let children: [Node]

        init(_ entry: CompareEntry) {
            self.entry = entry
            children = entry.children.map(Node.init)
        }
    }

    /// Data source and delegate, kept alive across SwiftUI updates.
    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        weak var outline: NSOutlineView?
        private(set) var roots: [Node] = []
        private var version = -1
        /// Expanding everything is handy for small results but slow for huge ones.
        static let expandAllLimit = 3000

        func update(_ entries: [CompareEntry], version: Int) {
            guard version != self.version, let outline else { return }
            self.version = version
            roots = entries.map(Node.init)
            outline.reloadData()
            if Self.count(roots) <= Self.expandAllLimit {
                outline.expandItem(nil, expandChildren: true)
            }
        }

        private static func count(_ nodes: [Node]) -> Int {
            nodes.reduce(nodes.count) { $0 + count($1.children) }
        }

        func outlineView(_: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? roots.count
        }

        func outlineView(_: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? roots[index]
        }

        func outlineView(_: NSOutlineView, isItemExpandable item: Any) -> Bool {
            !((item as? Node)?.children.isEmpty ?? true)
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node, let identifier = tableColumn?.identifier,
                  let column = Column(rawValue: identifier.rawValue) else { return nil }
            let cell = TextCell.make(in: outlineView, identifier: identifier)
            let entry = node.entry
            let field = cell.textField
            field?.textColor = .labelColor
            switch column {
            case .name:
                field?.stringValue = entry.name
                cell.imageView?.image = NSImage(
                    systemSymbolName: entry.isDirectory ? "folder" : "doc",
                    accessibilityDescription: nil
                )
                cell.setAccessibilityLabel("\(entry.name), \(CompareLabels.title(entry.status))")
            case .leftSize: field?.stringValue = TextCell.size(entry.left)
            case .rightSize: field?.stringValue = TextCell.size(entry.right)
            case .leftDate: field?.stringValue = TextCell.date(entry.left)
            case .rightDate: field?.stringValue = TextCell.date(entry.right)
            case .status:
                field?.stringValue = CompareLabels.title(entry.status)
                field?.textColor = CompareLabels.color(entry.status)
            }
            return cell
        }
    }
}

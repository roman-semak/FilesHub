import AppKit
import Features
import SwiftUI

/// The sync preview: one row per planned step (with a checkbox) followed by the conflicts that
/// won't be synchronized. An `NSTableView`, since a first sync can have many thousands of steps.
/// Space toggles the selected steps.
struct SyncActionsTable: NSViewRepresentable {
    let plan: SyncPlan?
    /// Changes whenever `plan` changes.
    let version: Int
    let isEnabled: Bool
    let onToggle: @MainActor ([RelativePath]) -> Void

    /// A row of the table.
    enum Row {
        case action(SyncAction)
        case conflict(SyncConflict)

        var path: RelativePath {
            switch self {
            case let .action(action): action.path
            case let .conflict(conflict): conflict.path
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ToggleTableView()
        table.style = .fullWidth
        table.rowHeight = 20
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel(String(localized: "Sync steps", bundle: .module))
        let titles = [
            "include": "",
            "action": String(localized: "Action", bundle: .module),
            "size": String(localized: "Size", bundle: .module),
            "path": String(localized: "Item", bundle: .module),
        ]
        let widths: [String: CGFloat] = ["include": 24, "action": 190, "size": 80, "path": 400]
        for id in ["include", "action", "size", "path"] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = titles[id] ?? ""
            column.width = widths[id] ?? 100
            table.addTableColumn(column)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.onToggleSelection = { [weak coordinator = context.coordinator] in coordinator?.toggleSelection() }
        context.coordinator.table = table
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.update(from: self)
    }

    /// Data source and delegate, kept alive across SwiftUI updates.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NSTableView?
        private(set) var rows: [Row] = []
        private var version = -1
        private var isEnabled = true
        private var onToggle: @MainActor ([RelativePath]) -> Void = { _ in }

        func update(from view: SyncActionsTable) {
            onToggle = view.onToggle
            let enabledChanged = isEnabled != view.isEnabled
            isEnabled = view.isEnabled
            guard view.version != version || enabledChanged, let table else { return }
            version = view.version
            let actions = view.plan?.actions.map(Row.action) ?? []
            let conflicts = view.plan?.conflicts.map(Row.conflict) ?? []
            let selection = table.selectedRowIndexes
            let oldPaths = rows.map(\.path)
            rows = actions + conflicts
            table.reloadData()
            // A toggle keeps the rows and the selection (so Space can be pressed again); a new plan
            // has other rows and starts without one.
            if oldPaths == rows.map(\.path) {
                table.selectRowIndexes(selection, byExtendingSelection: false)
            }
        }

        func toggleSelection() {
            guard let table, isEnabled else { return }
            let paths = table.selectedRowIndexes.compactMap { index -> RelativePath? in
                guard index < rows.count, case let .action(action) = rows[index] else { return nil }
                return action.path
            }
            if !paths.isEmpty {
                onToggle(paths)
            }
        }

        @objc private func checkboxClicked(_ sender: NSButton) {
            guard sender.tag < rows.count, case let .action(action) = rows[sender.tag] else { return }
            onToggle([action.path])
        }

        func numberOfRows(in _: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let identifier = tableColumn?.identifier, row < rows.count else { return nil }
            if identifier.rawValue == "include" {
                return checkbox(for: rows[row], at: row)
            }
            let cell = TextCell.make(in: tableView, identifier: identifier)
            let field = cell.textField
            field?.textColor = .labelColor
            switch (identifier.rawValue, rows[row]) {
            case let ("action", .action(action)):
                field?.stringValue = CompareLabels.title(action)
                field?.textColor = CompareLabels.color(action)
            case let ("action", .conflict(conflict)):
                field?.stringValue = CompareLabels.title(conflict.reason)
                field?.textColor = .systemOrange
            case let ("size", .action(action)):
                field?.stringValue = TextCell.size(action.item)
            case ("path", _):
                field?.stringValue = rows[row].path.description
            default:
                field?.stringValue = ""
            }
            return cell
        }

        private func checkbox(for row: Row, at index: Int) -> NSView {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkboxClicked(_:)))
            button.tag = index
            // Space on the table toggles too; the box itself shouldn't take keyboard focus.
            button.refusesFirstResponder = true
            switch row {
            case let .action(action):
                button.state = action.isIncluded ? .on : .off
                button.isEnabled = isEnabled
                button.setAccessibilityLabel(String(localized: "Include \(action.path.description)", bundle: .module))
            case .conflict:
                button.state = .off
                button.isEnabled = false
                button.setAccessibilityLabel(String(localized: "Not synchronized", bundle: .module))
            }
            return button
        }
    }
}

/// A table that reports Space, so the selected sync steps can be toggled from the keyboard.
final class ToggleTableView: NSTableView {
    var onToggleSelection: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            onToggleSelection?()
        } else {
            super.keyDown(with: event)
        }
    }
}

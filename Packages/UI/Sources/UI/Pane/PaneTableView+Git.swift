import AppKit
import Core
import Features

/// The Git column: shown only for folders in a repository; cells show a colored status letter.
extension PaneTableView.Coordinator {
    /// Takes a new status: shows or hides the column, and reloads the Git cells of the visible
    /// rows only. Rows scrolled in later are configured fresh in `tableView(_:viewFor:row:)`, so a
    /// status change costs the same in a 100k-row folder as in a small one.
    func applyGitStatus(_ new: GitStatusSnapshot?, to tableView: PaneNSTableView) {
        guard new != gitStatus,
              let index = tableView.tableColumns.firstIndex(where: { $0.identifier == PaneColumn.git.identifier })
        else { return }
        gitStatus = new
        let column = tableView.tableColumns[index]
        if column.isHidden != (new == nil) {
            column.isHidden = new == nil
            tableView.fitNameColumn()
        }
        guard new != nil else { return }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard visible.length > 0 else { return }
        tableView.reloadData(
            forRowIndexes: IndexSet(integersIn: visible.location ..< visible.location + visible.length),
            columnIndexes: [index]
        )
    }

    /// Shows `item`'s status in a Git cell (or clears it), with a tooltip and a VoiceOver label.
    func configureGitCell(_ cell: PaneTextCell, for item: FileItem) {
        let status = gitStatus?.status(of: item.path)
        cell.textField?.stringValue = status?.letter ?? ""
        cell.normalColor = theme.color(status.map(Self.colorRole) ?? .secondaryText)
        cell.toolTip = status?.title
        cell.textField?.setAccessibilityLabel(
            status.map { String(localized: "Git: \($0.title)", bundle: .module) } ?? ""
        )
    }

    private static func colorRole(for status: GitFileStatus) -> ThemeColorRole {
        switch status {
        case .modified: .gitModified
        case .added: .gitAdded
        case .deleted: .gitDeleted
        case .renamed: .gitRenamed
        case .untracked: .gitUntracked
        case .conflicted: .gitConflicted
        case .ignored: .gitIgnored
        }
    }
}

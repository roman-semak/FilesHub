import AppKit

/// Applying a theme: table-wide settings, then only the visible rows are re-styled. The rows'
/// data is never rebuilt, so switching themes costs the same in a 100k-row folder as in a small one.
extension PaneTableView.Coordinator {
    func applyTheme(_ new: PaneTheme, to tableView: PaneNSTableView) {
        guard new != theme else { return }
        theme = new
        themeUpdateCount += 1
        // A forced light/dark appearance applies to the whole scroll view (table, header, scroller).
        (tableView.enclosingScrollView ?? tableView).appearance = new.appearance
        let stripe = new.customStripe
        tableView.usesAlternatingRowBackgroundColors = stripe == nil
        tableView.backgroundColor = stripe == nil ? .controlBackgroundColor : new.color(.background)
        tableView.stripeColor = stripe
        let rowHeight = new.rowHeight
        if tableView.rowHeight != rowHeight {
            tableView.rowHeight = rowHeight
        }
        tableView.enumerateAvailableRowViews { rowView, _ in
            (rowView as? PaneRowView)?.theme = new
        }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard visible.length > 0 else { return }
        tableView.reloadData(
            forRowIndexes: IndexSet(integersIn: visible.location ..< visible.location + visible.length),
            columnIndexes: IndexSet(integersIn: 0 ..< tableView.numberOfColumns)
        )
    }

    /// Marks which visible row is the cursor, so a theme's cursor-row color follows it.
    func refreshCursorRows() {
        guard let tableView, !theme.usesSystemSelection else { return }
        let cursor = tableView.selectedRow
        tableView.enumerateAvailableRowViews { rowView, row in
            (rowView as? PaneRowView)?.isCursor = row == cursor
        }
    }
}

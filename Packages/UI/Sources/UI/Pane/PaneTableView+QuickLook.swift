import AppKit
import Quartz

/// Quick Look for the selected rows. The panel is a shared system window; the table becomes its
/// controller through the responder chain (see ``PaneNSTableView``), and the coordinator feeds it.
///
/// `@preconcurrency`: Quick Look's protocols predate Swift concurrency and aren't marked
/// `@MainActor`, but AppKit only calls them on the main thread, which is what our coordinator needs.
extension PaneTableView.Coordinator: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    /// Opens the panel for this table, or closes it if this table already shows it.
    func toggleQuickLook() {
        guard let tableView, let window = tableView.window, let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible,
           (panel.currentController as AnyObject?) === tableView
        {
            panel.orderOut(nil)
            return
        }
        window.makeFirstResponder(tableView)
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    /// Keeps a visible panel in step with the selection.
    func refreshQuickLook() {
        guard let tableView, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible, (panel.currentController as AnyObject?) === tableView
        else { return }
        panel.reloadData()
    }

    /// URLs of the selected rows that can be previewed, cursor row first.
    var previewItems: [URL] {
        guard let tableView else { return [] }
        var indexes = Array(tableView.selectedRowIndexes)
        if let cursor = indexes.firstIndex(of: tableView.selectedRow) {
            indexes.insert(indexes.remove(at: cursor), at: 0)
        }
        return indexes.compactMap { rows.indices.contains($0) ? actions.previewURL(rows[$0]) : nil }
    }

    func numberOfPreviewItems(in _: QLPreviewPanel?) -> Int {
        previewItems.count
    }

    func previewPanel(_: QLPreviewPanel?, previewItemAt index: Int) -> (any QLPreviewItem)? {
        let items = previewItems
        return items.indices.contains(index) ? items[index] as NSURL : nil
    }

    /// Arrow keys pressed while the panel is key move the table's cursor, like in Finder.
    func previewPanel(_: QLPreviewPanel?, handle event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown, let tableView else { return false }
        tableView.keyDown(with: event)
        return true
    }
}

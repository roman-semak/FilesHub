import AppKit
import Quartz

/// Quick Look for the selected tiles: the same arrangement as the table's (`PaneTableView+QuickLook.swift`).
/// The collection view becomes the panel's controller through the responder chain and the coordinator feeds it.
extension PaneIconView.Coordinator: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    /// Opens the panel for this view, or closes it if this view already shows it.
    func toggleQuickLook() {
        guard let collectionView, let window = collectionView.window,
              let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible,
           (panel.currentController as AnyObject?) === collectionView
        {
            panel.orderOut(nil)
            return
        }
        window.makeFirstResponder(collectionView)
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    /// Keeps a visible panel in step with the selection.
    func refreshQuickLook() {
        guard let collectionView, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible, (panel.currentController as AnyObject?) === collectionView
        else { return }
        panel.reloadData()
    }

    /// URLs of the selected items that can be previewed, the cursor first.
    var previewItems: [URL] {
        guard let collectionView else { return [] }
        let indexes = collectionView.selectionIndexPaths.map(\.item).filter(rows.indices.contains).sorted()
        let cursor = indexes.first { rows[$0].path == cursorPath }
        let ordered = (cursor.map { [$0] } ?? []) + indexes.filter { $0 != cursor }
        return ordered.compactMap { actions.previewURL(rows[$0]) }
    }

    func numberOfPreviewItems(in _: QLPreviewPanel?) -> Int {
        previewItems.count
    }

    func previewPanel(_: QLPreviewPanel?, previewItemAt index: Int) -> (any QLPreviewItem)? {
        let items = previewItems
        return items.indices.contains(index) ? items[index] as NSURL : nil
    }

    /// Arrow keys pressed while the panel is key move the cursor, like in Finder.
    func previewPanel(_: QLPreviewPanel?, handle event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown, let collectionView else { return false }
        collectionView.keyDown(with: event)
        return true
    }
}

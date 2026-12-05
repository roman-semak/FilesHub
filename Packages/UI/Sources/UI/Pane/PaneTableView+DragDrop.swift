import AppKit
import Core

/// Drag and drop: rows are dragged as files; files dropped on a folder row go into that folder,
/// anywhere else into the pane's folder.
extension PaneTableView.Coordinator {
    func tableView(_: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard rows.indices.contains(row) else { return nil }
        let item = rows[row]
        return FilePasteboard.item(for: item, provider: actions.providerID, fileURL: actions.previewURL(item))
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: any NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard let (folder, decision) = dropTarget(info, row: row, operation: operation) else {
            return []
        }
        if folder == root {
            // Highlight the whole pane rather than a gap between rows.
            tableView.setDropRow(-1, dropOperation: .on)
        }
        return decision == .move ? .move : .copy
    }

    func tableView(
        _: NSTableView,
        acceptDrop info: any NSDraggingInfo,
        row: Int,
        dropOperation operation: NSTableView.DropOperation
    ) -> Bool {
        guard let content = FilePasteboard.read(from: info.draggingPasteboard),
              let (folder, decision) = dropTarget(info, row: row, operation: operation)
        else { return false }
        return actions.onDrop(content, folder, decision)
    }

    /// The folder a drop goes into and how, or `nil` if it can't be dropped there.
    private func dropTarget(
        _ info: any NSDraggingInfo,
        row: Int,
        operation: NSTableView.DropOperation
    ) -> (VFSPath, DropDecision)? {
        guard let content = FilePasteboard.read(from: info.draggingPasteboard) else { return nil }
        var folder = root
        if operation == .on, rows.indices.contains(row), rows[row].kind == .directory {
            folder = rows[row].path
        }
        let decision = DropDecision.make(
            content, into: folder, provider: actions.providerID, allowed: info.draggingSourceOperationMask
        )
        return decision.map { (folder, $0) }
    }
}

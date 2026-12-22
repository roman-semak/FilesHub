import AppKit
import Core

/// Drag and drop for tiles: items are dragged as files; files dropped on a folder go into it, anywhere else
/// into the pane's folder (the same rules as the table, see `PaneTableView+DragDrop.swift`).
extension PaneIconView.Coordinator {
    func collectionView(_: NSCollectionView, canDragItemsAt _: Set<IndexPath>, with _: NSEvent) -> Bool {
        true
    }

    func collectionView(
        _: NSCollectionView,
        pasteboardWriterForItemAt indexPath: IndexPath
    ) -> (any NSPasteboardWriting)? {
        guard rows.indices.contains(indexPath.item) else { return nil }
        let item = rows[indexPath.item]
        return FilePasteboard.item(for: item, provider: actions.providerID, fileURL: actions.previewURL(item))
    }

    func collectionView(
        _: NSCollectionView,
        validateDrop info: any NSDraggingInfo,
        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation operation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        guard let (_, decision) = dropTarget(
            info,
            indexPath: proposedIndexPath.pointee as IndexPath,
            operation: operation.pointee
        ) else { return [] }
        return decision == .move ? .move : .copy
    }

    func collectionView(
        _: NSCollectionView,
        acceptDrop info: any NSDraggingInfo,
        indexPath: IndexPath,
        dropOperation operation: NSCollectionView.DropOperation
    ) -> Bool {
        guard let content = FilePasteboard.read(from: info.draggingPasteboard),
              let (folder, decision) = dropTarget(info, indexPath: indexPath, operation: operation)
        else { return false }
        return actions.onDrop(content, folder, decision)
    }

    /// The folder a drop goes into and how, or `nil` if it can't be dropped there.
    private func dropTarget(
        _ info: any NSDraggingInfo,
        indexPath: IndexPath?,
        operation: NSCollectionView.DropOperation
    ) -> (VFSPath, DropDecision)? {
        guard let content = FilePasteboard.read(from: info.draggingPasteboard) else { return nil }
        var folder = root
        if operation == .on, let index = indexPath?.item, rows.indices.contains(index),
           rows[index].kind == .directory
        {
            folder = rows[index].path
        }
        let decision = DropDecision.make(
            content, into: folder, provider: actions.providerID, allowed: info.draggingSourceOperationMask
        )
        return decision.map { (folder, $0) }
    }
}

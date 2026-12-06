import Core
import Foundation
import VFS

/// Warnings for items whose Drive name is shared with another item in the same folder.
extension GoogleDriveProvider: AnnotatingProvider {
    /// A warning for each of `items` that shares its Drive name (see ``GoogleDriveNames``).
    ///
    /// Answers from the cached listings only (the pane has just listed the folder, which refreshes
    /// them) and never sends a request; items of folders that aren't cached get no note.
    public func annotations(for items: [FileItem]) -> [VFSPath: ItemAnnotation] {
        var result: [VFSPath: ItemAnnotation] = [:]
        // Items come grouped by folder, so the folder's listing is looked up once per run of them.
        var folder: VFSPath?
        var listing: DriveListing?
        for item in items {
            guard let parent = item.path.parent else { continue }
            if parent != folder {
                folder = parent
                listing = listings[parent].flatMap { $0.duplicateCount > 0 ? $0 : nil }
            }
            guard let listing, listing.sharesName(item.name), let node = listing.nodes[item.name] else { continue }
            result[item.path] = ItemAnnotation(.warning, Self.duplicateMessage(drive: node.shownName, shown: item.name))
        }
        return result
    }

    static func duplicateMessage(drive: String, shown: String) -> String {
        String(
            localized: """
            Another item in this folder has the same name (“\(drive)”) on Google Drive; \
            this one is shown as “\(shown)”.
            """,
            bundle: .module
        )
    }
}

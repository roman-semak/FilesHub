import Core
import Foundation
import Operations
import VFS

/// "Create Archive…" waiting for its name, format and destination.
public struct ArchiveDraft {
    /// Identifies the dialog.
    public let id = UUID()
    /// Where the items are.
    public let source: any FileSystemProvider
    /// The items to pack.
    public let items: [FileItem]
    /// The other pane's folder, if the archive can be written there.
    public let otherFolder: Location?
    /// The items' own folder, if the archive can be written there.
    public let sameFolder: Location?
    /// The archive's name without extension.
    public var name: String
    /// Zip or tar.gz.
    public var format: ArchiveFormat = .zip
    /// Put the archive in the other pane (Total Commander's default) rather than next to the items.
    public var toOtherPane: Bool
    /// Why the last confirmation was refused, if it was.
    public var error: String?

    /// Creates a draft. The name defaults to the single item's name (without extension), or the
    /// folder's name for several items.
    /// - Parameter allowsSameFolder: `false` when `folder` isn't where the items are (a search
    ///   results pane), so the archive can only go to the other pane.
    init(
        source: any FileSystemProvider, items: [FileItem], folder: VFSPath, otherFolder: Location?,
        allowsSameFolder: Bool = true
    ) {
        self.source = source
        self.items = items
        self.otherFolder = otherFolder
        sameFolder = allowsSameFolder && source.capabilities.contains(.write) ? Location(source, folder) : nil
        toOtherPane = otherFolder != nil
        name = Self.suggestedName(items: items, folder: folder)
    }

    /// Where the archive goes with the current choice.
    public var destination: Location? {
        toOtherPane ? otherFolder ?? sameFolder : sameFolder ?? otherFolder
    }

    /// The archive's file name: the typed name plus the format's extension (unless already typed).
    public var fileName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let ext = "." + format.fileExtension
        return trimmed.lowercased().hasSuffix(ext) ? trimmed : trimmed + ext
    }

    static func suggestedName(items: [FileItem], folder: VFSPath) -> String {
        if items.count == 1, let item = items.first {
            guard item.kind != .directory, let dot = item.name.lastIndex(of: "."), dot != item.name.startIndex else {
                return item.name
            }
            return String(item.name[..<dot])
        }
        return folder.isRoot ? String(localized: "Archive", bundle: .module) : folder.name
    }
}

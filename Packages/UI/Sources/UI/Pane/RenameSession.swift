import Core
import Foundation

/// A name being edited in place in a pane (⇧F6 / F2).
///
/// It remembers the *item*, never its row: rows move while the folder changes underneath.
public struct RenameSession: Equatable, Sendable {
    /// Tells one editing session from the next, even for the same item.
    public let id = UUID()
    /// The item being renamed, as it was when editing started.
    public let item: FileItem

    /// Whether `row` still shows the item being renamed. A folder that replaced a file (or the other
    /// way round) under the same name is a different item.
    func isAbout(_ row: FileItem) -> Bool {
        row.path == item.path && row.kind == item.kind
    }

    /// What is selected when editing starts: the name without its extension, so typing keeps the
    /// extension. Folders and dotfiles are selected whole. In UTF-16 units, as AppKit counts.
    static func nameSelection(for item: FileItem) -> NSRange {
        let name = item.name as NSString
        let whole = NSRange(location: 0, length: name.length)
        guard item.kind != .directory, !item.name.hasPrefix(".") else { return whole }
        let pathExtension = name.pathExtension as NSString
        guard pathExtension.length > 0 else { return whole }
        return NSRange(location: 0, length: name.length - pathExtension.length - 1)
    }
}

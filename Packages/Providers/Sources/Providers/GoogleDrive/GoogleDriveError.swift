import Foundation

/// Google Drive quirks that make an operation impossible. Carried inside `VFSError.underlying`.
public enum GoogleDriveError: Error, Sendable, Hashable, LocalizedError {
    /// Several items in the folder have this name (see ``GoogleDriveNames``), so a write or copy
    /// onto it can't tell which one is meant. Holds the shown name.
    case ambiguousName(String)
    /// A Google Docs, Sheets, Slides or Drawings file: it can be read as an export, not changed.
    case readOnlyExport(String)
    /// A Workspace file keeps its type, so its new name must keep the export extension (e.g. `docx`).
    case exportExtensionRequired(String)
    /// The item is a shortcut; its target is changed where the target is, not through the shortcut.
    case shortcutIsReadOnly(String)
    /// The file was replaced while it was read and the revision the read started with is gone, so
    /// the read stopped rather than mix old and new bytes. Holds the shown name.
    case changedWhileReading(String)

    public var errorDescription: String? {
        switch self {
        case let .ambiguousName(name):
            String(
                localized: "Several items in this folder are named “\(name)”. Rename one of them first.",
                bundle: .module
            )
        case let .readOnlyExport(name):
            String(
                localized: "“\(name)” is a Google Docs, Sheets or Slides file. It can be copied out, but not replaced.",
                bundle: .module
            )
        case let .exportExtensionRequired(fileExtension):
            String(
                localized:
                "A Google Docs, Sheets or Slides file keeps its type: the name must end in “.\(fileExtension)”.",
                bundle: .module
            )
        case let .shortcutIsReadOnly(name):
            String(
                localized: "“\(name)” is a shortcut. Change the original file instead.",
                bundle: .module
            )
        case let .changedWhileReading(name):
            String(
                localized: "“\(name)” changed on Google Drive while it was being read. Try again.",
                bundle: .module
            )
        }
    }
}

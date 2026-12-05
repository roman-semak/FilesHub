import Core
import Foundation

/// A listed Drive item, as the provider uses it: what it is and which ids to use for it.
struct DriveNode: Sendable {
    enum Content: Sendable, Equatable {
        case folder
        case file
        /// A Google Workspace file, read as an export.
        case export(GoogleDriveExport)
    }

    /// The item's own id: what is moved, renamed, trashed or deleted.
    let id: String
    /// Where its content is: the id itself, or a shortcut's target (what is listed or read).
    let contentID: String
    /// The name in Drive.
    let storedName: String
    let content: Content
    let size: Int64?
    let modified: Date?
    let created: Date?
    let md5: String?
    let isShortcut: Bool

    /// The root of My Drive (`root` is Drive's alias for its id).
    static let root = DriveNode(
        id: "root", contentID: "root", storedName: "", content: .folder, size: nil, modified: nil, created: nil,
        md5: nil, isShortcut: false
    )

    private init(
        id: String, contentID: String, storedName: String, content: Content, size: Int64?, modified: Date?,
        created: Date?, md5: String?, isShortcut: Bool
    ) {
        self.id = id
        self.contentID = contentID
        self.storedName = storedName
        self.content = content
        self.size = size
        self.modified = modified
        self.created = created
        self.md5 = md5
        self.isShortcut = isShortcut
    }

    /// The node for `file`; `nil` for what isn't listed (Forms, Sites, shortcuts to those…).
    init?(_ file: DriveFile) {
        let shortcut = file.mimeType == GoogleDriveAPI.shortcutType ? file.shortcutDetails : nil
        if file.mimeType == GoogleDriveAPI.shortcutType, shortcut == nil {
            return nil
        }
        guard let content = Self.content(of: shortcut.map { $0.targetMimeType ?? "" } ?? file.mimeType) else {
            return nil
        }
        self.init(
            id: file.id, contentID: shortcut?.targetId ?? file.id, storedName: file.name, content: content,
            // A shortcut's own size and checksum aren't the target's: they are unknown here.
            size: shortcut == nil && content == .file ? file.size ?? 0 : nil,
            modified: file.modifiedTime, created: file.createdTime,
            md5: shortcut == nil ? file.md5Checksum : nil, isShortcut: shortcut != nil
        )
    }

    private static func content(of mimeType: String) -> Content? {
        if mimeType == GoogleDriveAPI.folderType {
            return .folder
        }
        if let export = GoogleDriveExport(rawValue: mimeType) {
            return .export(export)
        }
        return mimeType.hasPrefix(GoogleDriveAPI.workspacePrefix) || mimeType.isEmpty ? nil : .file
    }

    var isFolder: Bool {
        content == .folder
    }

    var export: GoogleDriveExport? {
        if case let .export(export) = content {
            return export
        }
        return nil
    }

    /// The name before duplicates are numbered.
    var shownName: String {
        GoogleDriveNames.shownName(storedName, export: export)
    }

    func item(at path: VFSPath) -> FileItem {
        FileItem(
            path: path, kind: isFolder ? .directory : .file, size: size, modified: modified, created: created
        )
    }
}

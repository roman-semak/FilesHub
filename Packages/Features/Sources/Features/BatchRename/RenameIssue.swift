import Foundation

/// Something wrong (or worth knowing) about one row of the rename preview.
public enum RenameIssue: Sendable, Hashable {
    /// The new name is empty or only spaces.
    case emptyName
    /// `.` and `..` can't be names.
    case reservedName
    /// The new name contains characters this file system doesn't allow (shown in the payload).
    case invalidCharacters(String)
    /// Longer than 255 bytes (UTF-8), the limit of APFS and most servers.
    case tooLong
    /// Another item of the batch gets the same name in the same folder.
    case duplicate
    /// An item that is not being renamed already has this name.
    case collision
    /// The name stays as it is; the item is left alone.
    case unchanged

    /// Whether Rename must stay disabled while this issue exists. Only ``unchanged`` is harmless.
    public var isBlocking: Bool {
        self != .unchanged
    }

    /// A short explanation for the preview table.
    public var message: String {
        switch self {
        case .emptyName:
            String(localized: "The name is empty.", bundle: .module)
        case .reservedName:
            String(localized: "“.” and “..” can’t be used as names.", bundle: .module)
        case let .invalidCharacters(characters):
            String(localized: "Not allowed here: \(characters)", bundle: .module)
        case .tooLong:
            String(localized: "The name is too long.", bundle: .module)
        case .duplicate:
            String(localized: "Another item gets the same name.", bundle: .module)
        case .collision:
            String(localized: "An item with this name already exists.", bundle: .module)
        case .unchanged:
            String(localized: "Unchanged", bundle: .module)
        }
    }
}

import Foundation

/// One entry of a directory listing, as reported by a provider.
///
/// Optional fields are `nil` when the provider does not know them. For example, FTP `LIST`
/// often has no creation date, and S3 has no permissions.
public struct FileItem: Hashable, Sendable, Identifiable {
    /// Full path of the entry inside its provider.
    public let path: VFSPath
    /// Entry kind.
    public let kind: FileKind
    /// Size in bytes; `nil` for directories or when unknown.
    public let size: Int64?
    /// Last modification date.
    public let modified: Date?
    /// Creation date.
    public let created: Date?
    /// POSIX permission bits (e.g. `0o644`).
    public let permissions: UInt16?
    /// `true` for dotfiles and entries with the hidden flag.
    public let isHidden: Bool
    /// Raw link target for symlinks. It may be relative and may point outside the provider.
    public let symlinkTarget: String?

    /// The path, unique within one listing.
    public var id: VFSPath {
        path
    }

    /// File name, the last path component.
    public var name: String {
        path.name
    }

    /// Creates an item. Fields default to "unknown".
    public init(
        path: VFSPath,
        kind: FileKind,
        size: Int64? = nil,
        modified: Date? = nil,
        created: Date? = nil,
        permissions: UInt16? = nil,
        isHidden: Bool? = nil,
        symlinkTarget: String? = nil
    ) {
        self.path = path
        self.kind = kind
        self.size = size
        self.modified = modified
        self.created = created
        self.permissions = permissions
        self.isHidden = isHidden ?? path.name.hasPrefix(".")
        self.symlinkTarget = symlinkTarget
    }
}

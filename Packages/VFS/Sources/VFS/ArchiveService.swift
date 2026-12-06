import Core
import Foundation

/// Archive formats DualPane can create (reading supports many more, see ``ArchiveService``).
public enum ArchiveFormat: String, CaseIterable, Hashable, Sendable {
    /// A `.zip` file (deflate).
    case zip
    /// A gzip-compressed POSIX tar file, `.tar.gz`.
    case tarGzip

    /// The file name extension, without the leading dot.
    public var fileExtension: String {
        switch self {
        case .zip: "zip"
        case .tarGzip: "tar.gz"
        }
    }
}

/// One entry to put into a new archive.
public struct ArchiveEntryHeader: Hashable, Sendable {
    /// The path inside the archive, components joined with `/`, e.g. `Photos/2024/a.jpg`.
    public var path: String
    /// `.file`, `.directory` or `.symlink`. Other kinds are not archived.
    public var kind: FileKind
    /// Size of the data that follows, in bytes (0 for folders and links).
    public var size: Int64
    /// Modification date.
    public var modified: Date?
    /// POSIX permission bits; a default is used when `nil`.
    public var permissions: UInt16?
    /// Link target, for symlinks.
    public var symlinkTarget: String?

    /// Creates a header.
    public init(
        path: String,
        kind: FileKind,
        size: Int64 = 0,
        modified: Date? = nil,
        permissions: UInt16? = nil,
        symlinkTarget: String? = nil
    ) {
        self.path = path
        self.kind = kind
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.symlinkTarget = symlinkTarget
    }
}

/// Turns entries into archive bytes, chunk by chunk, entirely in memory.
///
/// It never touches a file itself: each call returns the bytes produced so far, and the caller
/// writes them through a provider's ``FileWriter``. That way a new archive gets the same
/// `.dpart` + atomic rename (or atomic upload) as any copied file, on any provider.
///
/// Not `Sendable`: one encoder is used by one task, start to finish.
public protocol ArchiveEncoder: AnyObject {
    /// Starts an entry. For files, exactly `header.size` bytes must follow through ``append(_:)``.
    func begin(_ header: ArchiveEntryHeader) throws -> Data
    /// Adds file data to the current entry.
    func append(_ data: Data) throws -> Data
    /// Ends the archive and returns its last bytes. The encoder can't be used afterwards.
    func finish() throws -> Data
}

/// Opens archives as read-only file systems and creates new archives. The app provides the
/// implementation (libarchive, ADR 0015); the UI and the operation engine only see this protocol.
public protocol ArchiveService: Sendable {
    /// Whether a file with this name looks like an archive that can be browsed (by extension).
    func canOpen(name: String) -> Bool

    /// Opens `item` (a file of `provider`) as a read-only file system whose root is the archive's
    /// top level. A file on a remote provider is downloaded to a temporary file first; that task
    /// can be cancelled. Throws if the file is not an archive or can't be read.
    func open(_ item: FileItem, in provider: any FileSystemProvider) async throws -> any FileSystemProvider

    /// A new encoder for `format`.
    func makeEncoder(format: ArchiveFormat) throws -> any ArchiveEncoder
}

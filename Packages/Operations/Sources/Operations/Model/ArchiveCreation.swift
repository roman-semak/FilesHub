import Core
import Foundation
import VFS

/// The input of "Create Archive": items packed into one new archive file.
public struct ArchiveCreation: Sendable {
    /// Where the items come from.
    public var source: any FileSystemProvider
    /// The items to pack. Folders are packed with everything in them; each item becomes a
    /// top-level entry of the archive.
    public var items: [VFSPath]
    /// Where the archive is written.
    public var destination: any FileSystemProvider
    /// The archive's full path, extension included (e.g. `/Users/me/Desktop/Photos.zip`).
    public var target: VFSPath
    /// Zip or tar.gz.
    public var format: ArchiveFormat
    /// Makes the encoder (libarchive in the app; see ADR 0015).
    public var service: any ArchiveService

    /// Creates the request.
    public init(
        from source: any FileSystemProvider,
        items: [VFSPath],
        to destination: any FileSystemProvider,
        target: VFSPath,
        format: ArchiveFormat,
        service: any ArchiveService
    ) {
        self.source = source
        self.items = items
        self.destination = destination
        self.target = target
        self.format = format
        self.service = service
    }
}

/// One item to pack, with its path inside the archive.
struct ArchiveMember: Sendable {
    /// The item in the source provider.
    var item: FileItem
    /// Path inside the archive, e.g. `Photos/2024/a.jpg`.
    var entryPath: String
}

/// Why packing an item failed, besides provider errors.
public enum ArchiveCreationError: Error, Sendable, LocalizedError {
    /// The file grew or shrank while it was being packed; the archive would be inconsistent.
    case sizeChanged(VFSPath)

    public var errorDescription: String? {
        switch self {
        case let .sizeChanged(path):
            String(localized: "“\(path.name)” changed while it was being archived.", bundle: .module)
        }
    }
}

import Core
import Foundation
import VFS

/// The local file libarchive reads. For an archive on a server (or inside another archive) it is a
/// temporary copy, deleted when the last provider using it goes away.
final class ArchiveFile: Sendable {
    /// Where the bytes are.
    let url: URL
    /// The archive's own name, for messages.
    let displayName: String
    private let isTemporary: Bool

    private init(url: URL, displayName: String, isTemporary: Bool) {
        self.url = url
        self.displayName = displayName
        self.isTemporary = isTemporary
    }

    deinit {
        if isTemporary {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A file already on the local disk: read in place.
    static func local(_ url: URL, displayName: String) -> ArchiveFile {
        ArchiveFile(url: url, displayName: displayName, isTemporary: false)
    }

    /// Downloads `path` from `provider` into `directory`. Cancelling the calling task stops the
    /// download; a cancelled or failed download leaves no file behind.
    static func spool(
        _ path: VFSPath,
        from provider: any FileSystemProvider,
        into directory: URL
    ) async throws -> ArchiveFile {
        // Keep the extension: it tells the reader whether a `.gz` is a single compressed file.
        let url = directory.appendingPathComponent("DualPane-archive-\(UUID().uuidString)-\(path.name)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url)
        else {
            throw VFSError.permissionDenied(try VFSPath(directory.path))
        }
        // From here on the file is owned by `file`, whose deinit deletes it on every failure path.
        let file = ArchiveFile(url: url, displayName: path.name, isTemporary: true)
        defer { try? handle.close() }
        for try await chunk in provider.read(path, range: nil) {
            try Task.checkCancellation()
            try handle.write(contentsOf: chunk)
        }
        // A cancelled stream just ends: don't open a truncated archive.
        try Task.checkCancellation()
        return file
    }
}

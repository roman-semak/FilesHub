import Core
import Foundation
import VFS

/// Copying on the server.
extension GoogleDriveProvider {
    /// Copies a file with `files.copy`; nothing passes through this Mac. A shortcut copies its
    /// target; a Google Docs file stays a Docs file (its new name keeps the export extension).
    ///
    /// `files.copy` can't replace a file. To overwrite, the copy goes to `.<name>.dpart` first,
    /// then the old file is deleted and the copy renamed: at every moment one complete version exists.
    public func copy(
        _ from: VFSPath, to: VFSPath, options: WriteOptions, progress: @Sendable (Int64) -> Void
    ) async throws {
        let source = try await node(from)
        guard !source.isFolder else { throw VFSError.isADirectory(from) }
        guard let parent = to.parent else { throw VFSError.alreadyExists(to) }
        let listing = try await listing(parent)
        let existing = listing.nodes[to.name]
        if let existing {
            try checkReplaceable(existing, at: to, in: listing, overwrite: options.overwrite)
        }
        let name = try storedName(for: to, of: source)
        let folderID = listing.folder.contentID
        guard let existing else {
            let copied = try await copyFile(source, from, named: name, into: folderID, progress)
            remember(copied, at: to)
            return
        }
        let temp = ".\(name).dpart"
        if let leftover = listing.nodes[GoogleDriveNames.shownName(temp, export: source.export)] {
            await deleteQuietly(leftover.id)
        }
        let copied = try await copyFile(source, from, named: temp, into: folderID, progress)
        do {
            try await call(to) { try await $0.delete(existing.id) }
        } catch {
            // The old file is still there: drop the copy.
            await deleteQuietly(copied.id)
            throw error
        }
        forget(to)
        // From here the `.dpart` is the only full version: a failed rename leaves it for the user.
        let renamed = try await call(to) { try await $0.update(copied.id, DriveMetadata(name: name)) }
        remember(renamed, at: to)
    }

    private func copyFile(
        _ source: DriveNode, _ from: VFSPath, named name: String, into folderID: String,
        _ progress: @Sendable (Int64) -> Void
    ) async throws -> DriveFile {
        try Task.checkCancellation()
        let metadata = DriveMetadata(name: name, parents: [folderID])
        let copied = try await call(from) { try await $0.copy(source.contentID, metadata) }
        progress(source.size ?? copied.size ?? 0)
        if Task.isCancelled {
            await deleteQuietly(copied.id)
            throw CancellationError()
        }
        return copied
    }
}

import Core
import Foundation
import VFS

/// Writing, creating folders, moving, trashing and deleting.
public extension GoogleDriveProvider {
    /// Prepares a resumable upload (see ``GoogleDriveFileWriter``). Overwriting replaces the
    /// content of the existing file; Workspace files, shortcuts and duplicated names are refused.
    func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        guard let parent = path.parent else { throw VFSError.isADirectory(path) }
        let listing = try await listing(parent)
        let target: GoogleDriveFileWriter.Target
        if let existing = listing.nodes[path.name] {
            try checkReplaceable(existing, at: path, in: listing, overwrite: options.overwrite)
            target = .replace(fileID: existing.id)
        } else {
            target = .create(parentID: listing.folder.contentID, name: path.name)
        }
        return GoogleDriveFileWriter(client: client, destination: path, target: target, options: options) { file in
            await self.remember(file, at: path)
        }
    }

    /// Creates a folder; the parent must exist and the name must be free.
    func makeDirectory(_ path: VFSPath) async throws {
        guard let parent = path.parent else { throw VFSError.alreadyExists(path) }
        let listing = try await listing(parent)
        if listing.nodes[path.name] != nil {
            throw VFSError.alreadyExists(path)
        }
        let metadata = DriveMetadata(
            name: path.name, mimeType: GoogleDriveAPI.folderType, parents: [listing.folder.contentID]
        )
        let folder = try await call(path) { try await $0.create(metadata) }
        remember(folder, at: path)
    }

    /// A rename and a move between folders are one atomic `files.update`.
    func move(_ from: VFSPath, to: VFSPath) async throws {
        if to != from, to.hasPrefix(from) {
            throw VFSError.cannotMoveIntoItself(from)
        }
        guard let fromParent = from.parent, let toParent = to.parent else {
            throw VFSError.unsupported(String(localized: "Move", bundle: .module))
        }
        let source = try await node(from)
        let origin = try await listing(fromParent).folder.contentID
        let destination = try await listing(toParent)
        if destination.nodes[to.name] != nil {
            throw VFSError.alreadyExists(to)
        }
        let name = try storedName(for: to, of: source)
        let newParent = destination.folder.contentID
        let changesFolder = newParent != origin
        let moved = try await call(from) {
            try await $0.update(
                source.id, DriveMetadata(name: name),
                addParent: changesFolder ? newParent : nil, removeParent: changesFolder ? origin : nil
            )
        }
        forget(from)
        remember(moved, at: to)
    }

    /// Deletes for good, without Drive's trash (see ``trash(_:)``). A folder goes with everything
    /// in it, including items this provider doesn't list (e.g. Google Forms).
    func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard !path.isRoot else { throw VFSError.unsupported(String(localized: "Delete", bundle: .module)) }
        let node = try await node(path)
        // A shortcut to a folder is deleted alone: what it points to stays.
        if node.isFolder, !node.isShortcut, !recursive {
            let page = try await call(path) { try await $0.children(of: node.contentID, pageSize: 1, pageToken: nil) }
            if !page.files.isEmpty {
                throw VFSError.directoryNotEmpty(path)
            }
        }
        try await call(path) { try await $0.delete(node.id) }
        forget(path)
    }

    /// Moves the item to Drive's trash. Drive keeps no path for it, so no location is returned:
    /// it is put back from the trash on drive.google.com.
    func trash(_ path: VFSPath) async throws -> VFSPath? {
        guard !path.isRoot else { throw VFSError.unsupported(String(localized: "Move to Trash", bundle: .module)) }
        let node = try await node(path)
        _ = try await call(path) { try await $0.update(node.id, DriveMetadata(trashed: true)) }
        forget(path)
        return nil
    }
}

import Core
import Foundation
import VFS

extension DAVHandler {
    /// `MOVE` and `COPY` within the volume.
    ///
    /// Replacing an existing destination (`Overwrite: T`) never deletes it first: the old item is
    /// renamed to a hidden backup, the new one is put in place, and only then is the backup
    /// removed. If the move or copy fails or the request is dropped, the backup is renamed back
    /// (``ParkedReplace``). A plain file-over-file `COPY` needs no backup: the writer's commit is
    /// atomic.
    func transfer(_ head: HTTPRequestHead, from source: VFSPath, isMove: Bool) async throws -> HTTPResponse {
        guard let value = head.headers["Destination"] else { return .error(.badRequest) }
        // A destination outside this volume would be another server (RFC 4918 §9.8.4).
        guard let requested = paths.path(for: value) else { return .error(.badGateway) }
        guard source != paths.root, requested != paths.root else { return .error(.forbidden) }
        let overwrite = head.headers["Overwrite"]?.trimmingCharacters(in: .whitespaces).uppercased() != "F"
        if MetadataOverlay.owns(source.name) || MetadataOverlay.owns(requested.name) {
            return try await transferMetadata(from: source, to: requested, isMove: isMove, overwrite: overwrite)
        }
        guard let item = try await lookup(source) else { return .error(.notFound) }
        let destination = try await requireParentFolder(of: requested)
        guard destination != item.path, !destination.hasPrefix(item.path),
              provider.capabilities.contains(isMove ? .move : .write) else { return .error(.forbidden) }
        let existing = try await lookup(destination)
        if existing != nil, !overwrite {
            return .error(.preconditionFailed)
        }
        let isDeep = head.headers["Depth"]?.trimmingCharacters(in: .whitespaces) != "0"
        try await perform(item, to: destination, replacing: existing, isMove: isMove, isDeep: isDeep)
        return .empty(existing == nil ? .created : .noContent)
    }

    private func perform(
        _ item: FileItem, to destination: VFSPath, replacing existing: FileItem?, isMove: Bool, isDeep: Bool
    ) async throws {
        // `[self]` copies this (Sendable) struct into the closure; there is no reference cycle to avoid.
        let operation: @Sendable () async throws -> Void = { [self] in
            if isMove {
                try await provider.move(item.path, to: destination)
            } else {
                try await copyTree(item, to: destination, isDeep: isDeep, removesPartial: existing != nil)
            }
        }
        if let existing {
            if !isMove, item.kind != .directory, existing.kind != .directory {
                try await copyFile(item.path, to: existing.path, overwrite: true)
            } else {
                try await replacing(existing.path, movedFrom: isMove ? item.path : nil, with: operation)
            }
        } else {
            try await operation()
        }
        if isMove {
            await overlay.move(item.path, to: destination)
            await locks.forget(item.path)
        }
    }

    /// Moves `destination` aside, runs `operation`, then deletes the backup — or restores it if
    /// `operation` fails. `movedFrom` is the source of a `MOVE`, `nil` for a `COPY`.
    private func replacing(
        _ destination: VFSPath, movedFrom source: VFSPath?, with operation: @Sendable () async throws -> Void
    ) async throws {
        guard provider.capabilities.isSuperset(of: [.move, .delete]), let parent = destination.parent else {
            throw DAVRefusal(status: .forbidden)
        }
        let backup = try parent.appending(".\(destination.name).\(UUID().uuidString.prefix(8)).dpbak")
        let replacement = ParkedReplace(destination: destination, parked: backup)
        let provider = provider
        try await replacement.run(
            rename: { try await provider.move($0, to: $1) },
            discard: { path in
                do {
                    try await provider.delete(path, recursive: true)
                } catch {
                    Self.logger.error("A replaced item's backup could not be removed")
                }
            },
            completed: {
                // A `MOVE` may have happened and only its answer got lost.
                guard let source else { return false }
                return try await replacement.renamed(from: source) { try await provider.exists($0) }
            },
            fill: operation
        )
        await overlay.remove(destination)
        await locks.forget(destination)
    }

    /// Copies a file or folder through the provider's read and write streams (any provider can do
    /// it; ADR 0003). `isDeep == false` copies a folder without its contents (`Depth: 0`).
    /// With `removesPartial`, a folder copy that doesn't finish is deleted again: the sources are
    /// untouched, and what is left of it would keep the old item from getting its name back.
    private func copyTree(
        _ item: FileItem, to destination: VFSPath, isDeep: Bool, removesPartial: Bool = false
    ) async throws {
        guard item.kind == .directory else {
            try await copyFile(item.path, to: destination, overwrite: false)
            return
        }
        // Outside the `do`: if this fails, what is at `destination` isn't ours to delete.
        try await provider.makeDirectory(destination)
        guard isDeep else { return }
        do {
            for child in try await provider.listAll(item.path) where Self.isServed(child) {
                try Task.checkCancellation()
                try await copyTree(child, to: destination.appending(child.name), isDeep: true)
            }
            // A cancelled listing just ends, like a finished one.
            try Task.checkCancellation()
        } catch {
            if removesPartial {
                let provider = provider
                try? await ignoringCancellation { try await provider.delete(destination, recursive: true) }
            }
            throw error
        }
    }

    private func copyFile(_ source: VFSPath, to destination: VFSPath, overwrite: Bool) async throws {
        let writer = try await provider.write(destination, options: WriteOptions(overwrite: overwrite))
        do {
            for try await chunk in provider.read(source, range: nil) {
                try await writer.write(chunk)
            }
            // A cancelled stream just ends; don't publish what may be a truncated file.
            try Task.checkCancellation()
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
    }

    /// `MOVE`/`COPY` of Finder metadata stays in the overlay. Mixing a metadata name with a
    /// regular one would move data between the overlay and the remote, so it is refused.
    private func transferMetadata(
        from source: VFSPath, to destination: VFSPath, isMove: Bool, overwrite: Bool
    ) async throws -> HTTPResponse {
        guard MetadataOverlay.owns(source.name), MetadataOverlay.owns(destination.name) else {
            return .error(.forbidden)
        }
        guard let data = await overlay.data(at: source) else { return .error(.notFound) }
        let target = try await requireParentFolder(of: destination)
        let existed = await overlay.item(at: target) != nil
        if existed, !overwrite {
            return .error(.preconditionFailed)
        }
        guard await overlay.store(data, at: target) else { return .error(.insufficientStorage) }
        if isMove {
            await overlay.remove(source)
        }
        return .empty(existed ? .noContent : .created)
    }
}

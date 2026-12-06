import Core
import VFS

/// Turns an ``OperationRequest`` into a ``Plan`` by walking the sources (ADR 0005, phase 1).
///
/// Nothing is written while planning, so every check that can fail early (copy into itself,
/// invalid names, missing sources) fails before the first byte moves.
struct Planner {
    /// Reports running totals (items, bytes) while walking big trees.
    var onProgress: @Sendable (_ items: Int, _ bytes: Int64) -> Void = { _, _ in }

    func plan(_ request: OperationRequest) async throws -> Plan {
        switch request {
        case let .copy(transfer):
            try await planTransfer(transfer, isMove: false)
        case let .move(transfer):
            try await planTransfer(transfer, isMove: true)
        case let .rename(location, newName):
            try await planRename(location, newName: newName)
        case let .batchRename(batch):
            try await planBatchRename(batch)
        case let .makeDirectory(location):
            single(.makeDirectory(target: location.path, source: nil))
        case let .makeFile(location):
            single(.makeFile(location.path))
        case let .trash(provider, paths):
            try await planEach(paths, in: provider) { .trash($0) }
        case let .delete(provider, paths):
            try await planDelete(paths, in: provider)
        case let .createArchive(job):
            try await planArchive(job)
        }
    }

    // MARK: Copy and move

    private func planTransfer(_ transfer: Transfer, isMove: Bool) async throws -> Plan {
        if let name = transfer.targetName {
            guard transfer.items.count == 1 else { throw OperationError.targetNameNeedsSingleItem }
            try Self.validate(name)
        }
        var plan = Plan()
        for path in transfer.items {
            let item = try await stat(path, in: transfer.source)
            let target = try transfer.folder.appending(transfer.targetName ?? item.name)
            if transfer.isSameProvider {
                if item.kind == .directory, target.hasPrefix(item.path) {
                    throw OperationError.intoItself(item.path)
                }
                if target == item.path, isMove {
                    throw OperationError.sameLocation(item.path)
                }
            }
            if isMove, transfer.isSameProvider {
                // A rename is instant whatever the size: no need to walk the tree.
                plan.append(.moveItem(source: item, target: target))
            } else {
                try await plan.append(contentsOf: tree(item, in: transfer.source, to: target, removeSource: isMove))
            }
            onProgress(plan.totalItems, plan.totalBytes)
        }
        return plan
    }

    /// Steps that recreate `item` (and everything under it) at `target`: folders first, then their
    /// contents. When moving, emptied source folders are removed after their contents.
    func tree(
        _ item: FileItem,
        in provider: any FileSystemProvider,
        to target: VFSPath,
        removeSource: Bool
    ) async throws -> Plan {
        var plan = Plan()
        guard item.kind == .directory else {
            plan.append(.copyFile(source: item, target: target, removeSource: removeSource))
            return plan
        }
        plan.append(.makeDirectory(target: target, source: item))
        for child in try await children(of: item.path, in: provider) {
            try Task.checkCancellation()
            try await plan.append(contentsOf: tree(
                child,
                in: provider,
                to: target.appending(child.name),
                removeSource: removeSource
            ))
            onProgress(plan.totalItems, plan.totalBytes)
        }
        if removeSource {
            plan.append(.removeDirectory(item.path))
        }
        return plan
    }

    // MARK: Rename, Trash, delete

    private func planRename(_ location: Location, newName: String) async throws -> Plan {
        try Self.validate(newName)
        let item = try await stat(location.path, in: location.provider)
        guard let parent = item.path.parent else { throw OperationError.invalidName(newName) }
        return try single(.rename(source: item, target: parent.appending(newName)))
    }

    private func planEach(
        _ paths: [VFSPath],
        in provider: any FileSystemProvider,
        step: (FileItem) -> Step
    ) async throws -> Plan {
        var plan = Plan()
        for path in paths {
            try await plan.append(step(stat(path, in: provider)))
        }
        return plan
    }

    /// Post-order: a folder is deleted after everything in it, so cancelling mid-way leaves
    /// whole folders, never half-checked ones, and progress is per file.
    private func planDelete(_ paths: [VFSPath], in provider: any FileSystemProvider) async throws -> Plan {
        var plan = Plan()
        for path in paths {
            try await plan.append(contentsOf: deleteTree(stat(path, in: provider), in: provider))
        }
        return plan
    }

    private func deleteTree(_ item: FileItem, in provider: any FileSystemProvider) async throws -> Plan {
        var plan = Plan()
        if item.kind == .directory {
            for child in try await children(of: item.path, in: provider) {
                try Task.checkCancellation()
                try await plan.append(contentsOf: deleteTree(child, in: provider))
            }
        }
        plan.append(.delete(item))
        onProgress(plan.totalItems, plan.totalBytes)
        return plan
    }

    // MARK: Helpers

    private func single(_ step: Step) -> Plan {
        var plan = Plan()
        plan.append(step)
        return plan
    }

    func stat(_ path: VFSPath, in provider: any FileSystemProvider) async throws -> FileItem {
        do {
            return try await provider.stat(path)
        } catch let error as VFSError {
            throw OperationError.provider(error)
        }
    }

    private func children(of path: VFSPath, in provider: any FileSystemProvider) async throws -> [FileItem] {
        do {
            let items = try await provider.listAll(path)
            // A cancelled stream just ends, so a cancelled listing would look like an empty folder.
            try Task.checkCancellation()
            // Sorted, so steps (and tests) are deterministic whatever order the provider lists in.
            return items.sorted { $0.name < $1.name }
        } catch let error as VFSError {
            throw OperationError.provider(error)
        }
    }

    /// A single path component: not empty, no "/", not "." or "..".
    static func validate(_ name: String) throws {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw OperationError.invalidName(name)
        }
    }
}

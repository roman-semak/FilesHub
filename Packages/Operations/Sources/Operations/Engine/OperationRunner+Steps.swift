import Core
import Foundation
import VFS

extension OperationRunner {
    func perform(_ step: Step) async throws -> StepOutcome {
        switch step {
        case let .makeDirectory(target, source):
            return try await makeDirectory(redirected(target), source: source)
        case let .copyFile(source, target, removeSource):
            return try await copyFile(source, to: redirected(target), removeSource: removeSource)
        case let .moveItem(source, target):
            return try await moveItem(source, to: redirected(target))
        case let .createArchive(job, members):
            return try await createArchive(job, members: members)
        default:
            try await performSimple(step)
            return .done
        }
    }

    /// Steps that either succeed or throw.
    private func performSimple(_ step: Step) async throws {
        switch step {
        case let .removeDirectory(path):
            try await removeEmptiedDirectory(path)
        case let .removeSourceFile(path):
            try await source.delete(path, recursive: false)
        case let .rename(item, target):
            try await rename(item, to: target)
        case let .renameCycle(moves):
            try await renameCycle(moves)
        case let .makeFile(path):
            try await makeFile(path)
        case let .trash(item):
            try await trash(item)
        case let .delete(item):
            try await source.delete(item.path, recursive: false)
        case .makeDirectory, .copyFile, .moveItem, .createArchive:
            break // handled by `perform`
        }
    }

    private func removeEmptiedDirectory(_ path: VFSPath) async throws {
        do {
            try await source.delete(path, recursive: false)
        } catch VFSError.directoryNotEmpty, VFSError.notFound {
            // Something inside was skipped or appeared meanwhile: keep the folder.
        }
    }

    private func makeFile(_ path: VFSPath) async throws {
        let writer = try await destination.write(path, options: .init())
        do {
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
        journal.append(.created(path))
    }

    private func trash(_ item: FileItem) async throws {
        guard source.capabilities.contains(.trash), let trasher = source as? any TrashingProvider else {
            throw OperationError.unsupported(.unsupported("trash"))
        }
        let location = try await trasher.trash(item.path)
        journal.append(.trashed(item.path, location: location))
    }

    // MARK: Folders

    private func makeDirectory(_ target: VFSPath, source: FileItem?) async throws -> StepOutcome {
        do {
            try await destination.makeDirectory(target)
        } catch VFSError.alreadyExists {
            // A new folder (F7) with a taken name is an error; a copied folder merges or conflicts.
            guard let source, let existing = try await existingItem(at: target, in: destination) else {
                throw VFSError.alreadyExists(target)
            }
            if existing.kind == .directory {
                return .done // merge into it; files inside get their own conflicts
            }
            switch await decide(Conflict(source: source, existing: existing), target: target) {
            case .skip: return .skipped
            case .stop: throw StopRequested()
            case .keepBoth, .replace:
                let free = try await freeTarget(for: target, isDirectory: true, in: destination)
                try await destination.makeDirectory(free)
                redirects.append((target, free))
                return created(folder: free, source: source)
            }
        }
        return created(folder: target, source: source)
    }

    private func created(folder: VFSPath, source: FileItem?) -> StepOutcome {
        recordCreated(folder, movedFrom: request.kind == .move ? source?.path : nil)
        createdFolders.insert(folder)
        return .done
    }

    // MARK: Files

    private func copyFile(_ item: FileItem, to plannedTarget: VFSPath, removeSource: Bool) async throws -> StepOutcome {
        var target = plannedTarget
        var overwrite = false
        if let existing = try await existingItem(at: target, in: destination) {
            if source.id == destination.id, existing.path == item.path {
                // Copy into its own folder: make "a 2.txt", like Finder's Duplicate.
                target = try await freeTarget(for: target, isDirectory: false, in: destination)
            } else {
                switch await decide(Conflict(source: item, existing: existing), target: target) {
                case .replace: overwrite = true
                case .keepBoth: target = try await freeTarget(for: target, isDirectory: false, in: destination)
                case .skip: return .skipped
                case .stop: throw StopRequested()
                }
            }
        }
        try await transfer(item, to: target, overwrite: overwrite)
        recordCreated(target, movedFrom: removeSource ? item.path : nil)
        if removeSource {
            // A separate step: if deleting the source fails, a retry must not copy the file again.
            insert(Plan(steps: [.removeSourceFile(item.path)]))
        }
        return .done
    }

    /// Copies the data. Same provider with native copy: `copyfile`/server-side copy. Otherwise a
    /// read → write stream that commits only after the last chunk.
    private func transfer(_ item: FileItem, to target: VFSPath, overwrite: Bool) async throws {
        let options = WriteOptions(overwrite: overwrite, expectedSize: item.size, modified: item.modified)
        let meter = meter
        if source.id == destination.id, destination.capabilities.contains(.nativeCopy),
           let copier = destination as? any NativeCopyingProvider
        {
            try await copier.copy(item.path, to: target, options: options) { meter.setFileBytes($0) }
            return
        }
        let writer = try await destination.write(target, options: options)
        do {
            var copied: Int64 = 0
            for try await chunk in source.read(item.path, range: nil) {
                try await gate.waitIfPaused()
                try Task.checkCancellation()
                try await writer.write(chunk)
                copied += Int64(chunk.count)
                meter.setFileBytes(copied)
            }
            // A cancelled stream just ends; don't publish what may be a truncated file.
            try Task.checkCancellation()
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
    }

    // MARK: Moves and renames

    private func moveItem(_ item: FileItem, to plannedTarget: VFSPath) async throws -> StepOutcome {
        var target = plannedTarget
        if let existing = try await existingItem(at: target, in: destination) {
            if existing.kind == .directory, item.kind == .directory {
                try await mergeFolder(item, into: target)
                return .done
            }
            switch await decide(Conflict(source: item, existing: existing), target: target) {
            case .replace: return try await replaceByMove(item, target: target)
            case .keepBoth: target = try await freeTarget(
                    for: target,
                    isDirectory: item.kind == .directory,
                    in: destination
                )
            case .skip: return .skipped
            case .stop: throw StopRequested()
            }
        }
        do {
            try await destination.move(item.path, to: target)
            journal.append(.moved(from: item.path, to: target))
        } catch VFSError.crossDevice {
            try await insert(Planner().tree(item, in: source, to: target, removeSource: true))
        }
        return .done
    }

    /// Moves the folder's children into the existing folder one by one, then removes it if empty.
    private func mergeFolder(_ item: FileItem, into target: VFSPath) async throws {
        let children = try await source.listAll(item.path)
        try Task.checkCancellation()
        var plan = Plan()
        for child in children.sorted(by: { $0.name < $1.name }) {
            try plan.append(.moveItem(source: child, target: target.appending(child.name)))
        }
        plan.append(.removeDirectory(item.path))
        insert(plan)
    }

    /// Replaces a file by moving another onto it, without a moment where both could be lost:
    /// the old file is parked under a hidden name and only deleted once the move succeeded.
    /// A cancel or an error puts it back (``ParkedReplace``).
    private func replaceByMove(_ item: FileItem, target: VFSPath) async throws -> StepOutcome {
        guard let parent = target.parent else { throw VFSError.alreadyExists(target) }
        let parked = try parent.appending(".\(target.name).\(UUID().uuidString.prefix(8)).replaced")
        let replacement = ParkedReplace(destination: target, parked: parked)
        let provider = destination, moved = item.path
        do {
            try await replacement.run(
                rename: { try await provider.move($0, to: $1) },
                discard: { try await provider.delete($0, recursive: false) },
                completed: { try await replacement.renamed(from: moved) { try await provider.exists($0) } },
                fill: { try await provider.move(moved, to: target) }
            )
        } catch VFSError.crossDevice {
            // Other volume: copy with "replace" already decided, then delete the source.
            preDecided[target] = .replace
            insert(Plan(steps: [.copyFile(source: item, target: target, removeSource: true)]))
            return .done
        }
        journal.append(.moved(from: item.path, to: target))
        return .done
    }

    func rename(_ item: FileItem, to target: VFSPath) async throws {
        let caseOnly = item.name != target.name && item.name.lowercased() == target.name.lowercased()
        if caseOnly, let parent = target.parent {
            // On a case-insensitive volume "a" → "A" would collide with itself: go through a temp name.
            let temp = try parent.appending(".\(item.name).\(UUID().uuidString.prefix(8)).rename")
            let provider = source, original = item.path
            do {
                // A rename abandoned half-way may still be carried out afterwards, so wait for it.
                try await ignoringCancellation { try await provider.move(original, to: temp) }
                try Task.checkCancellation()
                try await provider.move(temp, to: target)
            } catch {
                // Does nothing if the first rename never happened.
                try? await ignoringCancellation { try await provider.move(temp, to: original) }
                throw error
            }
        } else {
            try await source.move(item.path, to: target)
        }
        journal.append(.moved(from: item.path, to: target))
    }
}

extension Plan {
    init(steps: [Step]) {
        self.init()
        for step in steps {
            append(step)
        }
    }
}

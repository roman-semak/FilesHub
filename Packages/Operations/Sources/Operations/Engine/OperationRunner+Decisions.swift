import Core
import VFS

extension OperationRunner {
    /// Answers a conflict from a one-off answer, the policy, an earlier "apply to all", or the resolver.
    func decide(_ conflict: Conflict, target: VFSPath) async -> ConflictDecision.Action {
        if let answer = preDecided.removeValue(forKey: target) {
            return answer
        }
        switch policy {
        case .skip:
            return .skip
        case .keepBoth:
            return .keepBoth
        case .overwrite where conflict.canReplace:
            return .replace
        case .overwriteIfNewer where conflict.canReplace:
            let newer = (conflict.source.modified ?? .distantPast) > (conflict.existing.modified ?? .distantPast)
            return newer ? .replace : .skip
        case .ask, .overwrite, .overwriteIfNewer:
            return await ask(conflict)
        }
    }

    private func ask(_ conflict: Conflict) async -> ConflictDecision.Action {
        // An earlier "replace all" can't apply to a file/folder clash: that one is asked separately.
        if let answer = conflictAnswerForAll, answer != .replace || conflict.canReplace {
            return answer
        }
        let decision = await resolver.resolve(conflict)
        if decision.applyToAll {
            conflictAnswerForAll = decision.action
        }
        // Replacing a folder with a file (or back) is never done, whatever the answer.
        if decision.action == .replace, !conflict.canReplace {
            return .skip
        }
        return decision.action
    }

    /// Answers an item failure from an earlier "skip all" or the resolver.
    func decide(_ failure: ItemFailure) async -> FailureDecision.Action {
        if skipAllFailures {
            return .skip
        }
        let decision = await resolver.resolve(failure)
        if decision.action == .skip, decision.applyToAll {
            skipAllFailures = true
        }
        return decision.action
    }

    /// The item at `path`, or `nil` if there is none.
    func existingItem(at path: VFSPath, in provider: any FileSystemProvider) async throws -> FileItem? {
        do {
            return try await provider.stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }

    /// A free "Keep Both" name next to `target`.
    func freeTarget(
        for target: VFSPath,
        isDirectory: Bool,
        in provider: any FileSystemProvider
    ) async throws -> VFSPath {
        guard let parent = target.parent else { throw VFSError.alreadyExists(target) }
        let name = try await UniqueName.make(for: target.name, isDirectory: isDirectory) { candidate in
            try await self.existingItem(at: parent.appending(candidate), in: provider) != nil
        }
        return try parent.appending(name)
    }

    /// `target` with any "Keep Both" folder renames applied.
    func redirected(_ target: VFSPath) -> VFSPath {
        for (from, to) in redirects.reversed() where target.hasPrefix(from) {
            var path = to
            for component in target.components.dropFirst(from.components.count) {
                // Components of an existing valid path, so appending can't fail.
                path = (try? path.appending(component)) ?? path
            }
            return path
        }
        return target
    }

    /// Records a created item unless it sits inside a folder this operation created.
    func recordCreated(_ target: VFSPath, movedFrom source: VFSPath? = nil) {
        guard !(target.parent.map(createdFolders.contains) ?? false) else { return }
        if let source {
            journal.append(.moved(from: source, to: target))
        } else {
            journal.append(.created(target))
        }
    }
}

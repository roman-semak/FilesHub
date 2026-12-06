import Core
import VFS

extension Planner {
    /// Checks every new name before anything is renamed, then orders the renames (``RenameSequencer``).
    /// Unchanged names are dropped. Two items aiming at the same name in one folder fail the whole
    /// batch up front: running it would end in a collision half-way.
    func planBatchRename(_ batch: BatchRename) async throws -> Plan {
        var moves: [RenameMove] = []
        var targets: Set<String> = []
        var sources: Set<VFSPath> = []
        for entry in batch.entries where entry.newName != entry.path.name {
            try Self.validate(entry.newName)
            guard let parent = entry.path.parent, sources.insert(entry.path).inserted else {
                throw OperationError.invalidName(entry.newName)
            }
            let target = try parent.appending(entry.newName)
            let key = "\(parent.string)\u{0}\(BatchRename.collisionKey(entry.newName))"
            guard targets.insert(key).inserted else { throw OperationError.duplicateName(entry.newName) }
            try Task.checkCancellation()
            try await moves.append(RenameMove(source: stat(entry.path, in: batch.provider), target: target))
            onProgress(moves.count, 0)
        }
        var plan = Plan()
        for unit in RenameSequencer.order(moves) {
            switch unit {
            case let .single(move): plan.append(.rename(source: move.source, target: move.target))
            case let .cycle(ring): plan.append(.renameCycle(ring))
            }
        }
        return plan
    }
}

import Core
import Foundation
import os
import VFS

extension OperationRunner {
    /// Runs a ring of renames (`a → b`, `b → a`) in two phases:
    /// 1. the first item steps aside to a hidden temporary name in its folder;
    /// 2. the others move into the names freed behind them, last one first, and the parked item
    ///    takes its target last.
    ///
    /// If any move fails, the moves already done are undone in reverse order, so the ring is never
    /// left half-way and no item keeps a temporary name. Only if that rollback fails too is the
    /// real state written to the journal (undo can then fix it) and logged.
    func renameCycle(_ ring: [RenameMove]) async throws {
        guard let first = ring.first, let parent = first.source.path.parent else { return }
        let temp = try parent.appending(".\(first.source.name).\(UUID().uuidString.prefix(8)).rename")
        var order: [(from: VFSPath, to: VFSPath)] = [(first.source.path, temp)]
        for move in ring.dropFirst().reversed() {
            order.append((move.source.path, move.target))
        }
        order.append((temp, first.target))
        var done: [(from: VFSPath, to: VFSPath)] = []
        do {
            for move in order {
                do {
                    try await source.move(move.from, to: move.to)
                } catch {
                    // The move may have happened and only its answer got lost.
                    if await happened(move) {
                        done.append(move)
                    }
                    throw error
                }
                done.append(move)
            }
        } catch {
            // In a task of its own: after a cancel, a network provider would refuse these moves too.
            let moved = done
            try? await ignoringCancellation { await self.rollBack(moved) }
            throw error
        }
        for move in ring {
            journal.append(.moved(from: move.source.path, to: move.target))
        }
    }

    /// Whether `move` was carried out. `false` when the provider can't be asked.
    private func happened(_ move: (from: VFSPath, to: VFSPath)) async -> Bool {
        let provider = source
        let answer = try? await ignoringCancellation {
            guard try await provider.exists(move.to) else { return false }
            return try await !provider.exists(move.from)
        }
        return answer ?? false
    }

    /// Undoes `done` in reverse order. Moves that can't be undone stay in the journal as they are.
    private func rollBack(_ done: [(from: VFSPath, to: VFSPath)]) async {
        var stranded: [(from: VFSPath, to: VFSPath)] = []
        for move in done.reversed() {
            do {
                try await source.move(move.to, to: move.from)
            } catch {
                Logger.operations
                    .error("Batch rename rollback failed: \(error.localizedDescription, privacy: .private)")
                stranded.append(move)
            }
        }
        for move in stranded.reversed() {
            journal.append(.moved(from: move.from, to: move.to))
        }
    }
}

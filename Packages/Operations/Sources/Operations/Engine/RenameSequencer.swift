import Core

/// One rename of a batch: the item and where it goes (same folder, new name).
struct RenameMove: Sendable, Equatable {
    let source: FileItem
    let target: VFSPath
}

/// A unit of work of a batch rename, in the order the engine runs them.
enum RenameUnit: Sendable, Equatable {
    /// A rename whose target is free by the time it runs.
    case single(RenameMove)
    /// Renames that wait on each other in a ring: each target is the next item's current name
    /// (`moves[i].target` collides with `moves[i + 1].source`, the last one with the first).
    case cycle([RenameMove])
}

/// Orders the renames of a batch so no rename hits a name that another item of the batch still
/// holds (ADR 0005 plan phase, M5 step B).
///
/// The renames form a graph where each item waits on at most one other: the batch item whose
/// current name it wants. Chains (`b → c`, `a → b`) run from their free end, like a topological
/// sort (Kahn's algorithm). What is left after that are rings; each becomes one ``RenameUnit/cycle(_:)``
/// that the runner breaks with a temporary name. Names are matched with
/// ``BatchRename/collisionKey(_:)``, so `a → B` waits on `b` even on a case-sensitive volume.
enum RenameSequencer {
    static func order(_ moves: [RenameMove]) -> [RenameUnit] {
        let occupant = occupants(of: moves)
        var waiters = Array(repeating: [Int](), count: moves.count)
        for (index, other) in occupant.enumerated() {
            if let other {
                waiters[other].append(index)
            }
        }
        var done = Array(repeating: false, count: moves.count)
        var units: [RenameUnit] = []
        var ready = moves.indices.filter { occupant[$0] == nil }
        var next = 0
        /// Runs every rename that became possible, in a stable order.
        func drain() {
            while next < ready.count {
                let index = ready[next]
                next += 1
                units.append(.single(moves[index]))
                done[index] = true
                ready += waiters[index].filter { !done[$0] }
            }
        }
        drain()
        for start in moves.indices where !done[start] {
            // Everything left waits on another item that is left, so walking forward must loop.
            let ring = cycle(from: start, occupant: occupant, done: done)
            units.append(.cycle(ring.map { moves[$0] }))
            for index in ring {
                done[index] = true
            }
            for index in ring {
                ready += waiters[index].filter { !done[$0] }
            }
            drain()
        }
        return units
    }

    /// For each move, the index of the other move whose current name its target takes.
    private static func occupants(of moves: [RenameMove]) -> [Int?] {
        var bySource: [String: Int] = [:]
        for (index, move) in moves.enumerated() {
            let key = key(move.source.path)
            if bySource[key] == nil {
                bySource[key] = index
            }
        }
        return moves.enumerated().map { index, move in
            guard let other = bySource[key(move.target)], other != index else { return nil }
            return other
        }
    }

    /// The ring reached by following occupants from `start` (which may lead into it).
    private static func cycle(from start: Int, occupant: [Int?], done: [Bool]) -> [Int] {
        var position: [Int: Int] = [:]
        var path: [Int] = []
        var current: Int? = start
        while let index = current, !done[index] {
            if let first = position[index] {
                return Array(path[first...])
            }
            position[index] = path.count
            path.append(index)
            current = occupant[index]
        }
        // Not reachable for a well-formed graph; treat what was walked as the ring.
        return path
    }

    private static func key(_ path: VFSPath) -> String {
        "\(path.parent?.string ?? "")\u{0}\(BatchRename.collisionKey(path.name))"
    }
}

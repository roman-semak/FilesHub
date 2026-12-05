import Core
import Foundation

/// How to update a table from one sorted row list to the next without a full `reloadData()`.
public enum RowDiff: Equatable, Sendable {
    /// Too many or reordering changes: reload everything (new folder, new sort, huge refresh).
    case reloadAll
    /// Apply in this order: `removed` (indexes in the old rows), then `inserted` (indexes in the new
    /// rows), then reload `reloaded` (indexes in the new rows) for items whose metadata changed.
    case incremental(removed: IndexSet, inserted: IndexSet, reloaded: IndexSet)

    /// No change.
    public static let none = RowDiff.incremental(removed: [], inserted: [], reloaded: [])

    /// Above this many inserts and removals, a full reload is cheaper than row animations.
    static let maxIncrementalChanges = 2000

    /// Computes the diff between two lists sorted by the same order, keyed by path. It runs in O(n).
    /// If rows present in both lists changed their relative order (a sort change, or an edit that
    /// moved a row), it returns ``reloadAll``.
    public static func between(_ old: [FileItem], _ new: [FileItem]) -> RowDiff {
        if old.isEmpty, new.isEmpty {
            return .none
        }
        // At least |Δcount| rows are inserted or removed, so a big jump can skip hashing every path.
        if old.isEmpty || new.isEmpty || abs(new.count - old.count) > maxIncrementalChanges {
            return .reloadAll
        }

        var newIndexByPath = [VFSPath: Int](minimumCapacity: new.count)
        for (index, item) in new.enumerated() {
            newIndexByPath[item.path] = index
        }

        var removed = IndexSet()
        var common: [(old: Int, new: Int)] = []
        common.reserveCapacity(min(old.count, new.count))
        for (index, item) in old.enumerated() {
            if let newIndex = newIndexByPath[item.path] {
                common.append((index, newIndex))
            } else {
                removed.insert(index)
            }
        }
        let insertedCount = new.count - common.count
        if removed.count + insertedCount > maxIncrementalChanges {
            return .reloadAll
        }

        // Surviving rows must keep their relative order, otherwise insert/remove can't express the change.
        for position in common.indices.dropFirst() where common[position].new <= common[position - 1].new {
            return .reloadAll
        }

        var inserted = IndexSet(integersIn: 0 ..< new.count)
        var reloaded = IndexSet()
        for pair in common {
            inserted.remove(pair.new)
            if old[pair.old] != new[pair.new] {
                reloaded.insert(pair.new)
            }
        }
        return .incremental(removed: removed, inserted: inserted, reloaded: reloaded)
    }
}

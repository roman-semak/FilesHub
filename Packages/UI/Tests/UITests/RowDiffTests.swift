import Core
import Foundation
import Testing
import UI

struct RowDiffTests {
    private func rows(_ names: String...) throws -> [FileItem] {
        try names.map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
    }

    @Test func emptyCases() throws {
        #expect(RowDiff.between([], []) == .none)
        #expect(try RowDiff.between([], rows("a")) == .reloadAll)
        #expect(try RowDiff.between(rows("a"), []) == .reloadAll)
    }

    @Test func identicalRowsProduceNoChanges() throws {
        #expect(try RowDiff.between(rows("a", "b"), rows("a", "b")) == .none)
    }

    @Test func insertsAndRemoves() throws {
        let diff = try RowDiff.between(rows("a", "b", "d"), rows("a", "c", "d", "e"))
        #expect(diff == .incremental(removed: [1], inserted: [1, 3], reloaded: []))
    }

    @Test func metadataChangeReloadsRow() throws {
        let old = try rows("a", "b")
        var new = old
        new[1] = try FileItem(path: VFSPath("/b"), kind: .file, size: 999)
        #expect(RowDiff.between(old, new) == .incremental(removed: [], inserted: [], reloaded: [1]))
    }

    @Test func reorderFallsBackToReloadAll() throws {
        #expect(try RowDiff.between(rows("a", "b", "c"), rows("c", "a", "b")) == .reloadAll)
    }

    @Test func hugeChangeFallsBackToReloadAll() throws {
        let old = try (0 ..< 10).map { try FileItem(path: VFSPath("/o\($0)"), kind: .file) }
        let new = try (0 ..< 3000).map { try FileItem(path: VFSPath("/n\($0)"), kind: .file) }
        #expect(RowDiff.between(old, new) == .reloadAll)
    }

    /// Applying the diff to the old array, the way NSTableView does, must give the new array.
    @Test(arguments: 0 ..< 50)
    func applyingDiffReproducesNewRows(seed: Int) throws {
        var generator = SeededGenerator(seed: UInt64(seed))
        let universe = try (0 ..< 40).map { try FileItem(path: VFSPath("/f\($0)"), kind: .file) }
        let old = FileSortOrder().sorted(universe.filter { _ in Bool.random(using: &generator) })
        let new = FileSortOrder().sorted(universe.filter { _ in Bool.random(using: &generator) })

        guard case let .incremental(removed, inserted, _) = RowDiff.between(old, new) else {
            #expect(old.isEmpty || new.isEmpty)
            return
        }
        var simulated = old
        for index in removed.reversed() {
            simulated.remove(at: index)
        }
        for index in inserted {
            simulated.insert(new[index], at: index)
        }
        #expect(simulated == new)
    }
}

/// A small deterministic RNG (SplitMix64), so randomized tests are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

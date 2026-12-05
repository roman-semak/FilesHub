import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

/// Run → undo → redo round trips: the tree must come back exactly.
struct UndoTests {
    /// The tree after the operation, after undo, and after redo.
    struct Trip {
        var after: [String: String]
        var undone: [String: String]
        var redone: [String: String]
    }

    private let start = ["/src/a.txt": "a", "/src/dir/b.txt": "b", "/dst/": ""]

    private func run(_ request: OperationRequest) async -> OperationResult {
        await OperationRunner(request, resolver: ScriptedResolver()).run()
    }

    /// Runs `request`, undoes it, redoes the undo's undo; returns the three snapshots.
    private func roundTrip(
        _ makeRequest: (InMemoryProvider) throws -> OperationRequest
    ) async throws -> Trip {
        let memory = InMemoryProvider()
        try await TestTree.make(start, in: memory)
        let request = try makeRequest(memory)
        let result = await run(request)
        let after = try await visible(memory)
        var redo: [OperationRequest] = []
        for undo in UndoPlanner.inverse(of: request, journal: result.journal) {
            let undone = await run(undo)
            redo += UndoPlanner.inverse(of: undo, journal: undone.journal)
        }
        let undone = try await visible(memory)
        for request in redo {
            _ = await run(request)
        }
        return try await Trip(after: after, undone: undone, redone: visible(memory))
    }

    /// The tree without the Trash folder.
    private func visible(_ memory: InMemoryProvider) async throws -> [String: String] {
        try await TestTree.snapshot(.root, in: memory).filter { !$0.key.hasPrefix(".Trash") }
    }

    @Test func copyUndoGoesToTrashAndRedoPutsItBack() async throws {
        let trip = try await roundTrip { memory in
            try .copy(Transfer(from: memory, items: [VFSPath("/src/dir")], to: memory, folder: VFSPath("/dst")))
        }
        #expect(trip.after["dst/dir/b.txt"] == "b")
        #expect(trip.undone["dst/dir/"] == nil)
        #expect(trip.undone["src/dir/b.txt"] == "b")
        #expect(trip.redone == trip.after)
    }

    @Test func moveAndRenameUndoAndRedo() async throws {
        let move = try await roundTrip { memory in
            try .move(Transfer(
                from: memory, items: [VFSPath("/src/dir"), VFSPath("/src/a.txt")], to: memory, folder: VFSPath("/dst")
            ))
        }
        #expect(move.undone == ["src/": "", "src/a.txt": "a", "src/dir/": "", "src/dir/b.txt": "b", "dst/": ""])
        #expect(move.redone == move.after)

        let rename = try await roundTrip { memory in
            try .rename(Location(memory, VFSPath("/src/a.txt")), newName: "z.txt")
        }
        #expect(rename.after["src/z.txt"] == "a")
        #expect(rename.undone["src/a.txt"] == "a" && rename.undone["src/z.txt"] == nil)
        #expect(rename.redone == rename.after)
    }

    @Test func trashUndoPutsBackAndNewFolderUndoTrashes() async throws {
        let trash = try await roundTrip { memory in
            try .trash(memory, [VFSPath("/src/dir")])
        }
        #expect(trash.after["src/dir/"] == nil)
        #expect(trash.undone["src/dir/b.txt"] == "b")
        #expect(trash.redone == trash.after)

        let folder = try await roundTrip { memory in
            try .makeDirectory(Location(memory, VFSPath("/new")))
        }
        #expect(folder.after["new/"] == "")
        #expect(folder.undone["new/"] == nil)
    }

    @Test func keepBothCopiesAndPermanentDeletes() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(start, in: memory)
        #expect(try UndoPlanner.inverse(of: .delete(memory, [VFSPath("/src")]), journal: []).isEmpty)
        let noTrash = FaultyProvider(base: memory, hiding: [.trash])
        let copy = try OperationRequest.copy(Transfer(
            from: noTrash, items: [VFSPath("/src/a.txt")], to: noTrash, folder: VFSPath("/dst")
        ))
        #expect(
            try UndoPlanner.inverse(of: copy, journal: [.created(VFSPath("/dst/a.txt"))]).isEmpty,
            "without a Trash an undo would have to delete permanently, so it isn't offered"
        )
    }
}

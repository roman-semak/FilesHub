import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct DeleteTests {
    static let tree = ["/a.txt": "a", "/dir/b.txt": "b", "/dir/c.txt": "c", "/dir/sub/d.txt": "d"]

    @Test func trashJournalsTheLocation() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let result = try await OperationRunner(
            .trash(memory, [VFSPath("/a.txt"), VFSPath("/dir")]),
            resolver: ScriptedResolver()
        ).run()
        #expect(result.state.skippedCount == 0)
        #expect(try result.journal == [
            .trashed(VFSPath("/a.txt"), location: VFSPath("/.Trash/a.txt")),
            .trashed(VFSPath("/dir"), location: VFSPath("/.Trash/dir")),
        ])
    }

    @Test func trashWithoutTrashCapabilityFails() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let noTrash = FaultyProvider(base: memory, hiding: [.trash])
        let result = try await OperationRunner(.trash(noTrash, [VFSPath("/a.txt")]), resolver: ScriptedResolver()).run()
        guard case .failed(.unsupported) = result.state else {
            Issue.record("expected unsupported, got \(result.state)")
            return
        }
        #expect(try await memory.readAll(VFSPath("/a.txt")) == Data("a".utf8))
    }

    @Test func permanentDeleteRemovesEverything() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let result = try await OperationRunner(
            .delete(memory, [VFSPath("/dir"), VFSPath("/a.txt")]),
            resolver: ScriptedResolver()
        ).run()
        #expect(result.state.skippedCount == 0)
        #expect(try await memory.listAll(.root).isEmpty)
    }

    @Test func deleteErrorMidwaySkipKeepsParents() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let faulty = try FaultyProvider(base: memory, faults: [Fault(.delete, path: VFSPath("/dir/c.txt"))])
        let result = try await OperationRunner(
            .delete(faulty, [VFSPath("/dir"), VFSPath("/a.txt")]),
            resolver: ScriptedResolver(failures: [.init(.skip)])
        ).run()
        #expect(result.state.skippedCount == 2, "c.txt and the folder that still holds it")
        #expect(try await TestTree.snapshot(.root, in: memory) == ["dir/": "", "dir/c.txt": "c"])
    }

    @Test func deleteCancelledMidwayKeepsTheRest() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.delete, after: 2, effect: .hang)])
        let paths = try [VFSPath("/dir"), VFSPath("/a.txt")]
        let task = Task { await OperationRunner(.delete(faulty, paths), resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await faulty.callCount(.delete) > 2 }
        task.cancel()
        #expect(await task.value.state.isCancelled)
        // Post-order: two files went first; the folders and the rest stay.
        #expect(try await TestTree.snapshot(.root, in: memory) == [
            "a.txt": "a", "dir/": "", "dir/sub/": "", "dir/sub/d.txt": "d",
        ])
    }

    @Test func newFolderAndFile() async throws {
        let memory = InMemoryProvider()
        let folder = try await OperationRunner(
            .makeDirectory(Location(memory, VFSPath("/new"))),
            resolver: ScriptedResolver()
        ).run()
        let file = try await OperationRunner(
            .makeFile(Location(memory, VFSPath("/new/x.txt"))),
            resolver: ScriptedResolver()
        ).run()
        #expect(try folder.journal == [.created(VFSPath("/new"))])
        #expect(try file.journal == [.created(VFSPath("/new/x.txt"))])
        #expect(try await TestTree.snapshot(.root, in: memory) == ["new/": "", "new/x.txt": ""])

        let resolver = ScriptedResolver(failures: [.init(.skip)])
        let taken = try await OperationRunner(.makeDirectory(Location(memory, VFSPath("/new"))), resolver: resolver)
            .run()
        #expect(taken.state.skippedCount == 1)
        #expect(await resolver.failures.count == 1)
    }
}

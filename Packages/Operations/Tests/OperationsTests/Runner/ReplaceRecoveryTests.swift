import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

/// A replace or a rename that goes through a hidden name, cut short by a cancel or an error: no
/// item may be left under that name. The provider rejects calls from cancelled tasks, like a
/// network server.
struct ReplaceRecoveryTests {
    private struct Setup {
        let memory = InMemoryProvider()

        func provider(_ faults: [Fault]) -> FaultyProvider {
            FaultyProvider(base: memory, faults: faults, abortsWhenCancelled: true)
        }

        func files() async throws -> [String: String] {
            try await TestTree.snapshot(.root, in: memory)
        }
    }

    private static let untouched = ["src/": "", "src/a.txt": "new", "dst/": "", "dst/a.txt": "old"]
    private static let replaced = ["src/": "", "dst/": "", "dst/a.txt": "new"]

    private func setUp() async throws -> Setup {
        let setup = Setup()
        try await TestTree.make(["/src/a.txt": "new", "/dst/a.txt": "old"], in: setup.memory)
        return setup
    }

    /// Moves `/src/a.txt` onto `/dst/a.txt`, answering "replace".
    private func replace(
        with provider: FaultyProvider,
        resolver: ScriptedResolver = ScriptedResolver(conflicts: [ConflictDecision(.replace)])
    ) throws -> Task<OperationResult, Never> {
        let transfer = try Transfer(
            from: provider, items: [VFSPath("/src/a.txt")], to: provider, folder: VFSPath("/dst")
        )
        return Task { await OperationRunner(.move(transfer), resolver: resolver).run() }
    }

    // MARK: Replace by move

    @Test func cancelWhileTheNewFileIsRenamedInRestoresTheOldOne() async throws {
        let setup = try await setUp()
        let provider = try setup.provider([Fault(.move, path: VFSPath("/src/a.txt"), effect: .hang)])
        let task = try replace(with: provider)
        try await TestTree.wait { await provider.callCount(.move) == 2 }
        task.cancel()
        #expect(await task.value.state.isCancelled)
        #expect(try await setup.files() == Self.untouched)
    }

    @Test func cancelRightAfterParkingRestoresTheOldFile() async throws {
        let setup = try await setUp()
        let gate = FaultGate()
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/dst/a.txt"), effect: .hold(gate))])
        let task = try replace(with: provider)
        try await TestTree.wait { await provider.callCount(.moveReply) == 1 }
        task.cancel()
        await gate.open()
        #expect(await task.value.state.isCancelled)
        #expect(try await setup.files() == Self.untouched)
    }

    /// The new file is in place when the cancel arrives: the old one must still be removed.
    @Test func cancelRightAfterRenamingInStillRemovesTheParkedFile() async throws {
        let setup = try await setUp()
        let gate = FaultGate()
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/src/a.txt"), effect: .hold(gate))])
        let task = try replace(with: provider)
        try await TestTree.wait { await provider.callCount(.moveReply) == 2 }
        task.cancel()
        await gate.open()
        let result = await task.value
        #expect(try await setup.files() == Self.replaced)
        #expect(try result.journal == [.moved(from: VFSPath("/src/a.txt"), to: VFSPath("/dst/a.txt"))])
    }

    @Test func aLostReplyToTheRenameCountsAsDone() async throws {
        let setup = try await setUp()
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/src/a.txt"))])
        let resolver = ScriptedResolver(conflicts: [ConflictDecision(.replace)])
        let result = try await replace(with: provider, resolver: resolver).value
        #expect(result.state.skippedCount == 0)
        #expect(await resolver.failures.isEmpty)
        #expect(try await setup.files() == Self.replaced)
    }

    @Test func aLostReplyToParkingRestoresTheOldFile() async throws {
        let setup = try await setUp()
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/dst/a.txt"), times: 1)])
        let result = try await replace(with: provider).value
        #expect(result.state.isCancelled, "the failure question is answered with stop")
        #expect(try await setup.files() == Self.untouched)
    }

    @Test func anErrorRenamingInRestoresTheOldFile() async throws {
        let setup = try await setUp()
        let provider = try setup.provider([Fault(.move, path: VFSPath("/src/a.txt"))])
        let result = try await replace(with: provider).value
        #expect(result.state.isCancelled)
        #expect(try await setup.files() == Self.untouched)
    }

    // MARK: Case-only rename

    private func renameToUppercase(
        with provider: FaultyProvider
    ) throws -> Task<OperationResult, Never> {
        let request = try OperationRequest.rename(Location(provider, VFSPath("/a.txt")), newName: "A.txt")
        return Task { await OperationRunner(request, resolver: ScriptedResolver()).run() }
    }

    @Test func cancelBetweenTheTwoHalvesOfACaseRenameRestoresTheName() async throws {
        let setup = Setup()
        try await TestTree.make(["/a.txt": "a"], in: setup.memory)
        let provider = setup.provider([Fault(.move, after: 1, times: 1, effect: .hang)])
        let task = try renameToUppercase(with: provider)
        try await TestTree.wait { await provider.callCount(.move) == 2 }
        task.cancel()
        #expect(await task.value.state.isCancelled)
        #expect(try await setup.files() == ["a.txt": "a"])
    }

    @Test func aLostReplyToTheFirstHalfOfACaseRenameRestoresTheName() async throws {
        let setup = Setup()
        try await TestTree.make(["/a.txt": "a"], in: setup.memory)
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/a.txt"), times: 1)])
        _ = try await renameToUppercase(with: provider).value
        #expect(try await setup.files() == ["a.txt": "a"])
    }

    // MARK: Rename rings

    @Test func cancelInTheMiddleOfARingRestoresEveryName() async throws {
        let setup = Setup()
        try await TestTree.make(["/d/a": "a", "/d/b": "b"], in: setup.memory)
        let provider = setup.provider([Fault(.move, after: 1, times: 1, effect: .hang)])
        let request = try OperationRequest.batchRename(BatchRename(provider: provider, entries: [
            BatchRename.Entry(path: VFSPath("/d/a"), newName: "b"),
            BatchRename.Entry(path: VFSPath("/d/b"), newName: "a"),
        ]))
        let task = Task { await OperationRunner(request, resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await provider.callCount(.move) == 2 }
        task.cancel()
        let result = await task.value
        #expect(result.state.isCancelled)
        #expect(result.journal.isEmpty)
        #expect(try await setup.files() == ["d/": "", "d/a": "a", "d/b": "b"])
    }

    @Test func aLostReplyInTheMiddleOfARingRestoresEveryName() async throws {
        let setup = Setup()
        try await TestTree.make(["/d/a": "a", "/d/b": "b"], in: setup.memory)
        // The very first move: `a` steps aside to the temporary name.
        let provider = try setup.provider([Fault(.moveReply, path: VFSPath("/d/a"), times: 1)])
        let request = try OperationRequest.batchRename(BatchRename(provider: provider, entries: [
            BatchRename.Entry(path: VFSPath("/d/a"), newName: "b"),
            BatchRename.Entry(path: VFSPath("/d/b"), newName: "a"),
        ]))
        _ = await OperationRunner(request, resolver: ScriptedResolver()).run()
        #expect(try await setup.files() == ["d/": "", "d/a": "a", "d/b": "b"])
    }
}

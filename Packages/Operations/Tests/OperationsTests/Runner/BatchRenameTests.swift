import Core
import Foundation
import Providers
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct BatchRenameTests {
    private func batch(
        _ provider: any FileSystemProvider,
        _ renames: [(String, String)]
    ) throws -> OperationRequest {
        try .batchRename(BatchRename(
            provider: provider,
            entries: renames.map { try BatchRename.Entry(path: VFSPath($0.0), newName: $0.1) }
        ))
    }

    private func run(
        _ request: OperationRequest,
        resolver: ScriptedResolver = ScriptedResolver()
    ) async -> OperationResult {
        await OperationRunner(request, resolver: resolver).run()
    }

    private func files(_ provider: any FileSystemProvider) async throws -> [String: String] {
        try await TestTree.snapshot(.root, in: provider)
    }

    // MARK: Ordering

    @Test func chainsRunFromTheFreeEnd() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b", "/d/c": "c"], in: memory)
        let result = try await run(batch(memory, [("/d/a", "b"), ("/d/b", "c"), ("/d/c", "d")]))
        #expect(result.state.skippedCount == 0)
        #expect(try await files(memory) == ["d/": "", "d/b": "a", "d/c": "b", "d/d": "c"])
    }

    @Test func swapsAndRingsGoThroughATemporaryName() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b", "/d/x": "x", "/d/y": "y", "/d/z": "z"], in: memory)
        let request = try batch(memory, [
            ("/d/a", "b"), ("/d/b", "a"), // swap
            ("/d/x", "y"), ("/d/y", "z"), ("/d/z", "x"), // ring of three
        ])
        let result = await run(request)
        #expect(result.state.skippedCount == 0)
        #expect(try await files(memory) == [
            "d/": "", "d/a": "b", "d/b": "a", "d/x": "z", "d/y": "x", "d/z": "y",
        ])
        #expect(result.journal.count == 5)
    }

    @Test func sequencerFindsChainsLeadingIntoRings() throws {
        func move(_ from: String, _ to: String) throws -> RenameMove {
            try RenameMove(source: FileItem(path: VFSPath("/d/\(from)"), kind: .file), target: VFSPath("/d/\(to)"))
        }
        // c waits on a, which is in the a ↔ b ring; e → f is independent.
        let units = try RenameSequencer.order([move("a", "b"), move("b", "a"), move("c", "a"), move("e", "f")])
        #expect(try units == [
            .single(move("e", "f")),
            .cycle([move("a", "b"), move("b", "a")]),
            .single(move("c", "a")),
        ])
    }

    @Test func caseOnlyRenamesAndCaseSwapsMatchCaseInsensitively() throws {
        func move(_ from: String, _ to: String) throws -> RenameMove {
            try RenameMove(source: FileItem(path: VFSPath("/d/\(from)"), kind: .file), target: VFSPath("/d/\(to)"))
        }
        #expect(try RenameSequencer.order([move("a", "A")]) == [.single(move("a", "A"))])
        let swap = try RenameSequencer.order([move("a", "B"), move("b", "A")])
        #expect(swap.count == 1)
        if case let .cycle(ring) = swap.first {
            #expect(ring.count == 2)
        } else {
            Issue.record("a → B, b → A is a ring on a case-insensitive volume")
        }
    }

    // MARK: Checks before anything runs

    @Test func duplicateTargetsFailBeforeAnyRename() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b"], in: memory)
        let result = try await run(batch(memory, [("/d/a", "x"), ("/d/b", "X")]))
        guard case .failed(.duplicateName) = result.state else {
            Issue.record("expected duplicateName, got \(result.state)")
            return
        }
        #expect(try await files(memory) == ["d/": "", "d/a": "a", "d/b": "b"])
    }

    @Test func invalidNameFailsBeforeAnyRename() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b"], in: memory)
        let result = try await run(batch(memory, [("/d/a", "ok"), ("/d/b", "x/y")]))
        guard case .failed(.invalidName) = result.state else {
            Issue.record("expected invalidName, got \(result.state)")
            return
        }
        #expect(try await files(memory) == ["d/": "", "d/a": "a", "d/b": "b"])
    }

    @Test func takenNameOutsideTheBatchIsAnErrorNeverAnOverwrite() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/keep": "keep"], in: memory)
        let resolver = ScriptedResolver(failures: [FailureDecision(.skip)])
        let result = try await run(batch(memory, [("/d/a", "keep")]), resolver: resolver)
        #expect(result.state.skippedCount == 1)
        #expect(await resolver.failures.count == 1)
        #expect(try await files(memory) == ["d/": "", "d/a": "a", "d/keep": "keep"])
    }

    // MARK: Errors and cancellation mid-way

    @Test func errorMidwayStopsWithEarlierRenamesKeptAndJournaled() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/1": "1", "/d/2": "2", "/d/3": "3"], in: memory)
        let faulty = try FaultyProvider(base: memory, faults: [Fault(.move, path: VFSPath("/d/2"))])
        let result = try await run(batch(faulty, [("/d/1", "one"), ("/d/2", "two"), ("/d/3", "three")]))
        #expect(result.state.isCancelled, "the scripted resolver answers Stop")
        #expect(try result.journal == [.moved(from: VFSPath("/d/1"), to: VFSPath("/d/one"))])
        #expect(try await files(memory) == ["d/": "", "d/one": "1", "d/2": "2", "d/3": "3"])
    }

    @Test func failingRingIsRolledBackWithoutTemporaryNames() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b", "/d/c": "c"], in: memory)
        // The ring's second move fails once: the first one (a to its temporary name) is undone.
        let faulty = FaultyProvider(base: memory, faults: [Fault(.move, after: 1, times: 1)])
        let resolver = ScriptedResolver(failures: [FailureDecision(.skip)])
        let result = try await run(batch(faulty, [("/d/a", "b"), ("/d/b", "c"), ("/d/c", "a")]), resolver: resolver)
        #expect(result.state.skippedCount == 1)
        #expect(result.journal.isEmpty)
        #expect(try await files(memory) == ["d/": "", "d/a": "a", "d/b": "b", "d/c": "c"])
    }

    @Test func retryAfterARingFailureCompletesIt() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/a": "a", "/d/b": "b"], in: memory)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.move, after: 1, times: 1)])
        let resolver = ScriptedResolver(failures: [FailureDecision(.retry)])
        let result = try await run(batch(faulty, [("/d/a", "b"), ("/d/b", "a")]), resolver: resolver)
        #expect(result.state.skippedCount == 0)
        #expect(try await files(memory) == ["d/": "", "d/a": "b", "d/b": "a"])
    }

    @Test func cancellationMidwayLeavesWholeRenamesOnly() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/d/1": "1", "/d/2": "2", "/d/3": "3"], in: memory)
        let faulty = try FaultyProvider(base: memory, faults: [Fault(.move, path: VFSPath("/d/2"), effect: .hang)])
        let request = try batch(faulty, [("/d/1", "one"), ("/d/2", "two"), ("/d/3", "three")])
        let task = Task { await run(request) }
        try await TestTree.wait { await faulty.callCount(.move) >= 2 }
        task.cancel()
        let result = await task.value
        #expect(result.state.isCancelled)
        #expect(try result.journal == [.moved(from: VFSPath("/d/1"), to: VFSPath("/d/one"))])
        #expect(try await files(memory) == ["d/": "", "d/one": "1", "d/2": "2", "d/3": "3"])
    }

    // MARK: Undo

    @Test func undoReversesTheWholeBatchIncludingSwaps() async throws {
        let memory = InMemoryProvider()
        let start = ["/d/a": "a", "/d/b": "b", "/d/c": "c"]
        try await TestTree.make(start, in: memory)
        let request = try batch(memory, [("/d/a", "b"), ("/d/b", "a"), ("/d/c", "c2")])
        let result = await run(request)
        let after = try await files(memory)
        let undo = UndoPlanner.inverse(of: request, journal: result.journal)
        #expect(undo.count == 1, "one undo step for the whole batch")
        var redo: [OperationRequest] = []
        for request in undo {
            let undone = await run(request)
            redo += UndoPlanner.inverse(of: request, journal: undone.journal)
        }
        #expect(try await files(memory) == ["d/": "", "d/a": "a", "d/b": "b", "d/c": "c"])
        for request in redo {
            _ = await run(request)
        }
        #expect(try await files(memory) == after)
    }

    // MARK: Real disk (case-insensitive APFS)

    @Test func caseSwapOnLocalDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("a".utf8).write(to: root.appendingPathComponent("a.txt"))
        try Data("b".utf8).write(to: root.appendingPathComponent("b.txt"))
        let local = LocalProvider()
        let folder = try VFSPath(root.path)
        let request = try OperationRequest.batchRename(BatchRename(provider: local, entries: [
            .init(path: folder.appending("a.txt"), newName: "B.txt"),
            .init(path: folder.appending("b.txt"), newName: "A.txt"),
        ]))
        let result = await run(request)
        #expect(result.state.skippedCount == 0)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        #expect(names == ["A.txt", "B.txt"])
        #expect(try String(contentsOf: root.appendingPathComponent("B.txt"), encoding: .utf8) == "a")
    }
}

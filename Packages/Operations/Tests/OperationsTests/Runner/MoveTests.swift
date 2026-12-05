import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct MoveTests {
    private func move(
        _ items: [String],
        from source: any FileSystemProvider,
        to destination: any FileSystemProvider,
        folder: String,
        resolver: ScriptedResolver = ScriptedResolver()
    ) async throws -> OperationResult {
        let transfer = try Transfer(
            from: source, items: items.map { try VFSPath($0) }, to: destination, folder: VFSPath(folder)
        )
        return await OperationRunner(.move(transfer), resolver: resolver).run()
    }

    @Test func sameProviderMoveRenames() async throws {
        let memory = FaultyProvider(base: InMemoryProvider())
        try await TestTree.make(["/src/dir/b.txt": "b", "/dst/": ""], in: memory)
        let result = try await move(["/src/dir"], from: memory, to: memory, folder: "/dst")
        #expect(await memory.callCount(.readChunk) == 0, "a rename doesn't copy data")
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(.root, in: memory) == [
            "src/": "",
            "dst/": "",
            "dst/dir/": "",
            "dst/dir/b.txt": "b",
        ])
        #expect(try result.journal == [.moved(from: VFSPath("/src/dir"), to: VFSPath("/dst/dir"))])
    }

    @Test func crossProviderMoveCopiesThenRemovesSources() async throws {
        let source = InMemoryProvider()
        let destination = InMemoryProvider(id: ProviderID("other"))
        try await TestTree.make(["/src/dir/b.txt": "b", "/src/dir/sub/c.txt": "c"], in: source)
        let result = try await move(["/src/dir"], from: source, to: destination, folder: "/")
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(.root, in: source) == ["src/": ""])
        #expect(try await TestTree.snapshot(.root, in: destination) == [
            "dir/": "", "dir/b.txt": "b", "dir/sub/": "", "dir/sub/c.txt": "c",
        ])
        #expect(try result.journal == [.moved(from: VFSPath("/src/dir"), to: VFSPath("/dir"))])
    }

    @Test func crossProviderMoveErrorMidwayKeepsTheSource() async throws {
        let source = InMemoryProvider()
        let base = InMemoryProvider(id: ProviderID("other"))
        try await TestTree.make(["/src/dir/a.txt": "a", "/src/dir/b.txt": "b", "/src/dir/c.txt": "c"], in: source)
        let destination = try FaultyProvider(base: base, faults: [Fault(.commit, path: VFSPath("/dir/b.txt"))])
        let result = try await move(
            ["/src/dir"], from: source, to: destination, folder: "/",
            resolver: ScriptedResolver(failures: [.init(.skip)])
        )
        #expect(result.state.skippedCount == 1)
        #expect(try await TestTree.snapshot(.root, in: source) == ["src/": "", "src/dir/": "", "src/dir/b.txt": "b"])
        #expect(try await TestTree.snapshot(.root, in: base) == ["dir/": "", "dir/a.txt": "a", "dir/c.txt": "c"])
    }

    /// Cancel mid-way: every file is either still at the source or fully at the destination.
    @Test func crossProviderMoveCancelledMidwayLosesNothing() async throws {
        let source = InMemoryProvider(chunkSize: 3)
        var files: [String: String] = [:]
        for index in 0 ..< 15 {
            files["/src/f\(index).txt"] = "file number \(index)"
        }
        try await TestTree.make(files, in: source)
        let base = InMemoryProvider(id: ProviderID("other"))
        let destination = FaultyProvider(base: base, faults: [Fault(.writeChunk, after: 20, effect: .hang)])
        let transfer = try Transfer(from: source, items: [VFSPath("/src")], to: destination, folder: .root)
        let task = Task { await OperationRunner(.move(transfer), resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await destination.callCount(.writeChunk) > 20 }
        task.cancel()
        #expect(await task.value.state.isCancelled)

        let left = try await TestTree.snapshot(VFSPath("/src"), in: source)
        let moved = try await TestTree.snapshot(VFSPath("/src"), in: base)
        #expect(!moved.isEmpty && !left.isEmpty)
        for (path, content) in files {
            let name = String(path.dropFirst("/src/".count))
            #expect(left[name] == content || moved[name] == content, "\(name) must survive")
        }
    }

    @Test func crossDeviceRenameFallsBackToCopyAndDelete() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/src/dir/b.txt": "b", "/dst/": ""], in: memory)
        let faulty = try FaultyProvider(base: memory, faults: [
            Fault(.move, path: VFSPath("/src/dir"), effect: .fail(.crossDevice(from: .root, to: .root))),
        ])
        let result = try await move(["/src/dir"], from: faulty, to: faulty, folder: "/dst")
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(.root, in: memory) == [
            "src/": "",
            "dst/": "",
            "dst/dir/": "",
            "dst/dir/b.txt": "b",
        ])
    }

    @Test func movingIntoExistingFolderMergesAndReplacesSafely() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make([
            "/src/dir/b.txt": "new b", "/src/dir/new.txt": "n",
            "/dst/dir/b.txt": "old b", "/dst/dir/keep.txt": "k",
        ], in: memory)
        let resolver = ScriptedResolver(conflicts: [.init(.replace)])
        let result = try await move(["/src/dir"], from: memory, to: memory, folder: "/dst", resolver: resolver)
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(.root, in: memory) == [
            "src/": "", "dst/": "", "dst/dir/": "",
            "dst/dir/b.txt": "new b", "dst/dir/keep.txt": "k", "dst/dir/new.txt": "n",
        ])
        #expect(await resolver.conflicts.count == 1, "only the file clashes; folders merge")
    }

    @Test func renameHandlesCaseOnlyChangesAndTakenNames() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a.txt": "a", "/b.txt": "b"], in: memory)
        let renamed = try await OperationRunner(
            .rename(Location(memory, VFSPath("/a.txt")), newName: "A.txt"), resolver: ScriptedResolver()
        ).run()
        #expect(try renamed.journal == [.moved(from: VFSPath("/a.txt"), to: VFSPath("/A.txt"))])
        #expect(try await TestTree.snapshot(.root, in: memory) == ["A.txt": "a", "b.txt": "b"])

        let resolver = ScriptedResolver(failures: [.init(.skip)])
        let taken = try await OperationRunner(
            .rename(Location(memory, VFSPath("/A.txt")), newName: "b.txt"), resolver: resolver
        ).run()
        #expect(taken.state.skippedCount == 1)
        #expect(try await TestTree.snapshot(.root, in: memory) == ["A.txt": "a", "b.txt": "b"])
        let failure = try #require(await resolver.failures.first)
        guard case .alreadyExists = failure.error else {
            Issue.record("expected alreadyExists, got \(failure.error)")
            return
        }
    }
}

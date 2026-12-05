import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct ConflictTests {
    private func copyOntoExisting(
        answers: [ConflictDecision] = [],
        policy: ConflictPolicy = .ask,
        files: [String: String] = ["/src/a.txt": "new"],
        existing: [String: String] = ["/dst/a.txt": "old"]
    ) async throws -> RunOutcome {
        let memory = InMemoryProvider()
        try await TestTree.make(files.merging(existing) { $1 }, in: memory)
        // The top-level entries under /src are what the user selected.
        let names = Set(files.keys.map { $0.dropFirst("/src/".count).split(separator: "/")[0] })
        let items = try names.sorted().map { try VFSPath("/src/\($0)") }
        let resolver = ScriptedResolver(conflicts: answers)
        let transfer = try Transfer(from: memory, items: items, to: memory, folder: VFSPath("/dst"))
        let result = try await OperationRunner(.copy(transfer), policy: policy, resolver: resolver).run()
        return try await RunOutcome(
            result: result,
            files: TestTree.snapshot(VFSPath("/dst"), in: memory),
            resolver: resolver
        )
    }

    @Test func eachAnswer() async throws {
        let replacedRun = try await copyOntoExisting(answers: [.init(.replace)])
        #expect(replacedRun.result.state.skippedCount == 0)
        #expect(replacedRun.files == ["a.txt": "new"])

        let skippedRun = try await copyOntoExisting(answers: [.init(.skip)])
        #expect(skippedRun.result.state.skippedCount == 1)
        #expect(skippedRun.files == ["a.txt": "old"])

        let bothRun = try await copyOntoExisting(answers: [.init(.keepBoth)])
        #expect(bothRun.result.state.skippedCount == 0)
        #expect(bothRun.files == ["a.txt": "old", "a 2.txt": "new"])

        let stoppedRun = try await copyOntoExisting(answers: [.init(.stop)])
        #expect(stoppedRun.result.state.isCancelled)
        #expect(stoppedRun.files == ["a.txt": "old"])
    }

    @Test func applyToAllAsksOnce() async throws {
        let resultRun = try await copyOntoExisting(
            answers: [.init(.keepBoth, applyToAll: true)],
            files: ["/src/a.txt": "1", "/src/b.txt": "2", "/src/c.txt": "3"],
            existing: ["/dst/a.txt": "x", "/dst/b.txt": "x", "/dst/c.txt": "x"]
        )
        #expect(resultRun.result.state.skippedCount == 0)
        #expect(await resultRun.resolver.conflicts.count == 1)
        #expect(resultRun.files == [
            "a.txt": "x", "b.txt": "x", "c.txt": "x", "a 2.txt": "1", "b 2.txt": "2", "c 2.txt": "3",
        ])
    }

    @Test func policiesAnswerWithoutAsking() async throws {
        let skipRun = try await copyOntoExisting(policy: .skip)
        #expect(skipRun.result.state.skippedCount == 1 && skipRun.files == ["a.txt": "old"])
        #expect(await skipRun.resolver.conflicts.isEmpty)

        let overwriteFilesRun = try await copyOntoExisting(policy: .overwrite)
        #expect(overwriteFilesRun.files == ["a.txt": "new"])

        // overwriteIfNewer: the destination written later is newer, so it is kept.
        let memory = InMemoryProvider()
        let old = Date(timeIntervalSince1970: 1000)
        let new = Date(timeIntervalSince1970: 2000)
        try await TestTree.make(["/src/": "", "/dst/": ""], in: memory)
        try await memory.writeAll(VFSPath("/src/older.txt"), data: Data("src".utf8), options: .init(modified: old))
        try await memory.writeAll(VFSPath("/dst/older.txt"), data: Data("dst".utf8), options: .init(modified: new))
        try await memory.writeAll(VFSPath("/src/newer.txt"), data: Data("src".utf8), options: .init(modified: new))
        try await memory.writeAll(VFSPath("/dst/newer.txt"), data: Data("dst".utf8), options: .init(modified: old))
        let transfer = try Transfer(
            from: memory, items: [VFSPath("/src/older.txt"), VFSPath("/src/newer.txt")],
            to: memory, folder: VFSPath("/dst")
        )
        let result = try await OperationRunner(.copy(transfer), policy: .overwriteIfNewer, resolver: ScriptedResolver())
            .run()
        #expect(result.state.skippedCount == 1)
        #expect(try await TestTree.snapshot(VFSPath("/dst"), in: memory) == ["older.txt": "dst", "newer.txt": "src"])
    }

    @Test func foldersMergeAndFileFolderClashKeepsBoth() async throws {
        let mergedRun = try await copyOntoExisting(
            files: ["/src/dir/b.txt": "b"],
            existing: ["/dst/dir/c.txt": "c"]
        )
        #expect(mergedRun.result.state.skippedCount == 0)
        #expect(mergedRun.files == ["dir/": "", "dir/b.txt": "b", "dir/c.txt": "c"])
        #expect(await mergedRun.resolver.conflicts.isEmpty)
        #expect(
            try mergedRun.result.journal == [.created(VFSPath("/dst/dir/b.txt"))],
            "the merged folder isn’t ours to undo"
        )

        // "replace all" can't turn a file into a folder: that clash is asked separately.
        let clashRun = try await copyOntoExisting(
            answers: [.init(.replace, applyToAll: true), .init(.keepBoth)],
            files: ["/src/a.txt": "new", "/src/dir/b.txt": "b"],
            existing: ["/dst/a.txt": "old", "/dst/dir": "a file"]
        )
        #expect(clashRun.result.state.skippedCount == 0)
        #expect(clashRun.files == ["a.txt": "new", "dir": "a file", "dir 2/": "", "dir 2/b.txt": "b"])
        let conflicts = await clashRun.resolver.conflicts
        #expect(conflicts.count == 2)
        #expect(conflicts.last?.canReplace == false)
    }
}

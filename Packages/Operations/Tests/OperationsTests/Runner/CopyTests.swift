import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct CopyTests {
    static let tree = ["/src/a.txt": "abc", "/src/dir/b.txt": "12345", "/src/dir/sub/": ""]
    static let copied = ["src/": "", "src/a.txt": "abc", "src/dir/": "", "src/dir/b.txt": "12345", "src/dir/sub/": ""]

    private func copy(
        _ items: [String],
        from source: any FileSystemProvider,
        to destination: any FileSystemProvider,
        folder: String = "/dst",
        resolver: ScriptedResolver = ScriptedResolver()
    ) async throws -> OperationResult {
        let transfer = try Transfer(
            from: source,
            items: items.map { try VFSPath($0) },
            to: destination,
            folder: VFSPath(folder)
        )
        return await OperationRunner(.copy(transfer), resolver: resolver).run()
    }

    @Test func copiesTreeAcrossProvidersWithExactProgress() async throws {
        let source = InMemoryProvider(chunkSize: 2)
        let destination = InMemoryProvider(id: ProviderID("other"))
        try await TestTree.make(Self.tree, in: source)
        try await TestTree.make(["/dst/": ""], in: destination)
        let snapshots = SnapshotLog()
        let transfer = try Transfer(from: source, items: [VFSPath("/src")], to: destination, folder: VFSPath("/dst"))
        let runner = OperationRunner(.copy(transfer), resolver: ScriptedResolver()) { snapshots.append($0) }
        let result = await runner.run()

        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(VFSPath("/dst"), in: destination) == Self.copied)
        #expect(try await TestTree.snapshot(VFSPath("/src"), in: source).count == 4, "the source is untouched")
        #expect(try result.journal == [.created(VFSPath("/dst/src"))], "only the top-level item is journaled")
        let last = try #require(snapshots.values.last)
        #expect(last.phase == .finished)
        #expect(last.completedItems == 5 && last.totalItems == 5)
        #expect(last.completedBytes == 8 && last.totalBytes == 8)
    }

    @Test func sameProviderUsesNativeCopyOtherwiseStreams() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree.merging(["/dst/": ""]) { $1 }, in: memory)
        let same = FaultyProvider(base: memory)
        _ = try await copy(["/src"], from: same, to: same)
        #expect(await same.callCount(.copy) == 2)
        #expect(await same.callCount(.write) == 0)

        let other = FaultyProvider(base: InMemoryProvider(id: ProviderID("other")))
        try await TestTree.make(["/dst/": ""], in: other)
        _ = try await copy(["/src"], from: memory, to: other)
        #expect(await other.callCount(.copy) == 0)
        #expect(await other.callCount(.write) == 2)
    }

    @Test func copyIntoOwnFolderMakesNumberedDuplicate() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let result = try await copy(["/src/a.txt"], from: memory, to: memory, folder: "/src")
        #expect(result.state.skippedCount == 0)
        #expect(try await memory.readAll(VFSPath("/src/a 2.txt")) == Data("abc".utf8))
        #expect(try result.journal == [.created(VFSPath("/src/a 2.txt"))])
    }

    /// Cancel while chunks are being written: every file that exists at the destination is
    /// complete, and the operation reports "cancelled".
    @Test func cancellationMidwayLeavesOnlyCompleteFiles() async throws {
        let source = InMemoryProvider(chunkSize: 4)
        var files: [String: String] = [:]
        for index in 0 ..< 20 {
            files[String(format: "/src/f%02d.txt", index)] = "content-\(index)-xxxx"
        }
        try await TestTree.make(files, in: source)
        let destinationBase = InMemoryProvider(id: ProviderID("other"))
        try await TestTree.make(["/dst/": ""], in: destinationBase)
        let destination = FaultyProvider(base: destinationBase, faults: [Fault(.writeChunk, after: 25, effect: .hang)])
        let transfer = try Transfer(from: source, items: [VFSPath("/src")], to: destination, folder: VFSPath("/dst"))
        let task = Task { await OperationRunner(.copy(transfer), resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await destination.callCount(.writeChunk) > 25 }
        task.cancel()
        let result = await task.value

        #expect(result.state.isCancelled)
        let copied = try await TestTree.snapshot(VFSPath("/dst/src"), in: destinationBase)
        #expect(!copied.isEmpty && copied.count < 20)
        for (name, content) in copied {
            #expect(files["/src/" + name] == content, "\(name) must be complete")
        }
    }

    @Test func errorMidwaySkipRetryStopAndSkipAll() async throws {
        let failing = try VFSPath("/dst/src/f1.txt")
        func run(
            faults: [Fault],
            answers: [FailureDecision]
        ) async throws -> RunOutcome {
            let source = InMemoryProvider()
            try await TestTree.make(["/src/f0.txt": "0", "/src/f1.txt": "1", "/src/f2.txt": "2"], in: source)
            let base = InMemoryProvider(id: ProviderID("other"))
            try await TestTree.make(["/dst/": ""], in: base)
            let resolver = ScriptedResolver(failures: answers)
            let result = try await copy(
                ["/src"], from: source, to: FaultyProvider(base: base, faults: faults), resolver: resolver
            )
            return try await RunOutcome(
                result: result, files: TestTree.snapshot(VFSPath("/dst/src"), in: base), resolver: resolver
            )
        }

        let skipRun = try await run(faults: [Fault(.writeChunk, path: failing)], answers: [.init(.skip)])
        #expect(skipRun.result.state.skippedCount == 1)
        #expect(skipRun.files == ["f0.txt": "0", "f2.txt": "2"])

        let retryRun = try await run(
            faults: [Fault(.writeChunk, path: failing, times: 1)],
            answers: [.init(.retry)]
        )
        #expect(retryRun.result.state.skippedCount == 0)
        #expect(retryRun.files == ["f0.txt": "0", "f1.txt": "1", "f2.txt": "2"])

        let stopRun = try await run(faults: [Fault(.writeChunk, path: failing)], answers: [.init(.stop)])
        #expect(stopRun.result.state.isCancelled)
        #expect(stopRun.files == ["f0.txt": "0"])

        let allRun = try await run(
            faults: [Fault(.writeChunk)],
            answers: [.init(.skip, applyToAll: true)]
        )
        #expect(allRun.result.state.skippedCount == 3)
        #expect(allRun.files.isEmpty)
        #expect(await allRun.resolver.failures.count == 1, "skip-all must not ask again")
    }

    @Test func planningErrorFailsTheOperation() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(Self.tree, in: memory)
        let result = try await copy(["/src"], from: memory, to: memory, folder: "/src/dir")
        guard case .failed(.intoItself) = result.state else {
            Issue.record("expected intoItself, got \(result.state)")
            return
        }
        #expect(try await TestTree.snapshot(VFSPath("/src"), in: memory).count == 4, "nothing was written")
    }
}

/// Thread-safe list of progress snapshots.
final class SnapshotLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [OperationProgress] = []

    var values: [OperationProgress] {
        lock.withLock { storage }
    }

    func append(_ value: OperationProgress) {
        lock.withLock { storage.append(value) }
    }
}

import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct PauseTests {
    @Test func pausedOperationWaitsThenResumes() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/src/a.txt": "a", "/src/b.txt": "b", "/dst/": ""], in: memory)
        let gate = PauseGate()
        await gate.pause()
        let transfer = try Transfer(from: memory, items: [VFSPath("/src")], to: memory, folder: VFSPath("/dst"))
        let runner = OperationRunner(.copy(transfer), resolver: ScriptedResolver(), gate: gate)
        let task = Task { await runner.run() }
        try await TestTree.wait { runner.progress.phase == .running }
        try await Task.sleep(for: .milliseconds(30))
        #expect(runner.progress.completedItems == 0, "nothing runs while paused")
        await gate.resume()
        #expect(await task.value.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(VFSPath("/dst"), in: memory).count == 3)
    }

    @Test func cancellingAPausedOperation() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a.txt": "a"], in: memory)
        let gate = PauseGate()
        await gate.pause()
        let runner = try OperationRunner(.delete(memory, [VFSPath("/a.txt")]), resolver: ScriptedResolver(), gate: gate)
        let task = Task { await runner.run() }
        try await TestTree.wait { runner.progress.phase == .running }
        task.cancel()
        #expect(await task.value.state.isCancelled)
        #expect(try await memory.readAll(VFSPath("/a.txt")) == Data("a".utf8))
    }

    @Test func gateIsANoOpWhenOpen() async throws {
        let gate = PauseGate()
        try await gate.waitIfPaused()
        await gate.pause()
        #expect(await gate.isPaused)
        await gate.resume()
        try await gate.waitIfPaused()
    }
}

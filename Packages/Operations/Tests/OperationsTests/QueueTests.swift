import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct QueueTests {
    /// Three folders whose deletion hangs until cancelled.
    private func makeHangingDeletes() async throws -> (FaultyProvider, [VFSPath]) {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a/": "", "/b/": "", "/c/": ""], in: memory)
        let paths = try ["/a", "/b", "/c"].map { try VFSPath($0) }
        return (FaultyProvider(base: memory, faults: [Fault(.delete, effect: .hang)]), paths)
    }

    @Test func runsAtMostTwoAtATimeAndStartsTheNextWhenOneEnds() async throws {
        let (faulty, paths) = try await makeHangingDeletes()
        let queue = FileOperationQueue(resolver: ScriptedResolver())
        let ids = await paths.asyncMap { await queue.enqueue(.delete(faulty, [$0])) }
        try await TestTree.wait { await faulty.callCount(.delete) == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(await faulty.callCount(.delete) == 2, "the third waits for a free slot")

        await queue.cancel(ids[0])
        #expect(await queue.result(of: ids[0]).state.isCancelled)
        try await TestTree.wait { await faulty.callCount(.delete) == 3 }
        await queue.cancel(ids[1])
        await queue.cancel(ids[2])
        #expect(await queue.result(of: ids[1]).state.isCancelled)
        #expect(await queue.result(of: ids[2]).state.isCancelled)
        #expect(await queue.activeCount == 0)
    }

    @Test func cancellingAQueuedOperationNeverRunsIt() async throws {
        let (faulty, paths) = try await makeHangingDeletes()
        let queue = FileOperationQueue(maxConcurrent: 1, resolver: ScriptedResolver())
        let first = await queue.enqueue(.delete(faulty, [paths[0]]))
        let second = await queue.enqueue(.delete(faulty, [paths[1]]))
        await queue.cancel(second)
        #expect(await queue.result(of: second).state.isCancelled)
        try await TestTree.wait { await faulty.callCount(.delete) == 1 }
        await queue.cancel(first)
        _ = await queue.result(of: first)
        #expect(await faulty.callCount(.delete) == 1)
        #expect(try await faulty.base.stat(paths[1]).kind == .directory)
    }

    @Test func pauseAndResumeARunningOperation() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a.txt": "a"], in: memory)
        let gated = FaultyProvider(base: memory)
        let queue = FileOperationQueue(resolver: ScriptedResolver())
        let id = try await queue.enqueue(.trash(gated, [VFSPath("/a.txt")]))
        await queue.pause(id)
        await queue.resume(id)
        #expect(await queue.result(of: id).state.skippedCount == 0)
        #expect(await gated.callCount(.trash) == 1)
    }

    @Test func eventsDescribeTheLifeCycle() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a.txt": "a"], in: memory)
        let queue = FileOperationQueue(resolver: ScriptedResolver())
        let id = try await queue.enqueue(.makeDirectory(Location(memory, VFSPath("/new"))))
        var seen: [String] = []
        for await event in queue.events {
            switch event {
            case let .added(eventID, kind):
                #expect(eventID == id && kind == .makeDirectory)
                seen.append("added")
            case .stateChanged:
                seen.append("state")
            case .progress:
                break
            case let .finished(_, result):
                #expect(try result.journal == [.created(VFSPath("/new"))])
                seen.append("finished")
            }
            if seen.last == "finished" {
                break
            }
        }
        #expect(seen == ["added", "state", "finished"])
    }
}

extension Sequence {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var result: [T] = []
        for element in self {
            try await result.append(transform(element))
        }
        return result
    }
}

import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Features

struct SyncExecutorTests {
    let fixture: CompareFixture

    init() async throws {
        fixture = try await CompareFixture()
        try await fixture.put("new.txt", "fresh", on: .left)
        try await fixture.put("dir/inner/deep.txt", "deep", on: .left)
        try await fixture.put("sub/changed.txt", "new content", age: 60, on: .left)
        try await fixture.put("sub/changed.txt", "old", age: 0, on: .right)
        try await fixture.put("extra.txt", "extra", on: .right)
        try await fixture.putBoth("same.txt", "s")
    }

    private func run(_ plan: SyncPlan, resolver: any ConflictResolver = ScriptedAnswers()) async -> SyncReport {
        let batches = SyncExecutor.batches(for: plan, left: fixture.left, right: fixture.right)
        return await SyncExecutor.run(batches, submit: SyncExecutor.direct(resolver: resolver))
    }

    @Test func mirrorMakesTheRightSideEqual() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        let report = await run(plan)
        #expect(report.state.skipped == 0)
        #expect(report.completedBatches == report.totalBatches)
        #expect(await fixture.text("new.txt", on: .right) == "fresh")
        #expect(await fixture.text("dir/inner/deep.txt", on: .right) == "deep")
        #expect(await fixture.text("sub/changed.txt", on: .right) == "new content")
        #expect(await !fixture.exists("extra.txt", on: .right))
        // Deleted means Trash: the file is still there.
        #expect(try await fixture.rightDisk.listAll(InMemoryProvider.trashFolder).map(\.name) == ["extra.txt"])
        let again = try await fixture.compare(CompareOptions(mode: .content))
        #expect(again.summary.differences == 0)
    }

    @Test func batchesGroupByFolderAndPutDeletionsLast() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        let batches = SyncExecutor.batches(for: plan, left: fixture.left, right: fixture.right)
        #expect(batches.map(\.request.kind) == [.copy, .copy, .trash])
        #expect(batches.map(\.policy) == [.skip, .overwrite, .skip])
        #expect(batches[0].paths.map(\.description) == ["dir", "new.txt"])
    }

    @Test func twoWayCopiesBothWays() async throws {
        try await fixture.put("fromRight.txt", "r", on: .right)
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .twoWay)
        let report = await run(plan)
        #expect(report.state.skipped == 0)
        #expect(await fixture.text("fromRight.txt", on: .left) == "r")
        #expect(await fixture.text("extra.txt", on: .left) == "extra")
        #expect(await fixture.exists("extra.txt", on: .right))
    }

    @Test func excludedActionsDoNotRun() async throws {
        var plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        plan.setIncluded(false, for: [RelativePath(["extra.txt"]), RelativePath(["sub", "changed.txt"])])
        let report = await run(plan)
        #expect(report.state.skipped == 0)
        #expect(await fixture.exists("extra.txt", on: .right))
        #expect(await fixture.text("sub/changed.txt", on: .right) == "old")
        #expect(await fixture.text("new.txt", on: .right) == "fresh")
    }

    @Test func aFileThatAppearedSinceTheCompareIsNotOverwritten() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .update)
        try await fixture.put("new.txt", "made meanwhile", on: .right)
        let report = await run(plan)
        #expect(report.state.skipped == 1)
        #expect(await fixture.text("new.txt", on: .right) == "made meanwhile")
    }

    @Test func cancellationMidSyncStopsBeforeDeletions() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        let hanging = try fixture.rightRoot.appending("new.txt")
        let faulty = FaultyProvider(base: fixture.rightDisk, faults: [Fault(.writeChunk, path: hanging, effect: .hang)])
        let right = Location(faulty, fixture.rightRoot)
        let batches = SyncExecutor.batches(for: plan, left: fixture.left, right: right)
        let task = Task { await SyncExecutor.run(batches, submit: SyncExecutor.direct(resolver: ScriptedAnswers())) }
        try await waitUntil { await faulty.callCount(.writeChunk) >= 1 }
        task.cancel()
        let report = await task.value
        #expect(report.state.isCancelled)
        // No half-written file, and nothing was deleted.
        #expect(await !fixture.exists("new.txt", on: .right))
        #expect(await fixture.exists("extra.txt", on: .right))
    }

    @Test func errorMidSyncWithStopEndsTheSync() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        let failing = try fixture.rightRoot.appending("new.txt")
        let faulty = FaultyProvider(base: fixture.rightDisk, faults: [Fault(.commit, path: failing)])
        let resolver = ScriptedAnswers(failures: [FailureDecision(.stop)])
        let batches = SyncExecutor.batches(for: plan, left: fixture.left, right: Location(faulty, fixture.rightRoot))
        let report = await SyncExecutor.run(batches, submit: SyncExecutor.direct(resolver: resolver))
        #expect(report.state.isCancelled)
        #expect(await resolver.failures.count == 1)
        #expect(await !fixture.exists("new.txt", on: .right))
        #expect(await fixture.exists("extra.txt", on: .right))
        #expect(await fixture.text("sub/changed.txt", on: .right) == "old")
    }

    @Test func errorMidSyncWithSkipGoesOn() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        let failing = try fixture.rightRoot.appending("new.txt")
        let faulty = FaultyProvider(base: fixture.rightDisk, faults: [Fault(.commit, path: failing)])
        let resolver = ScriptedAnswers(failures: [FailureDecision(.skip)])
        let batches = SyncExecutor.batches(for: plan, left: fixture.left, right: Location(faulty, fixture.rightRoot))
        let report = await SyncExecutor.run(batches, submit: SyncExecutor.direct(resolver: resolver))
        #expect(report.state.skipped == 1)
        #expect(await !fixture.exists("new.txt", on: .right))
        #expect(await fixture.text("dir/inner/deep.txt", on: .right) == "deep")
        #expect(await !fixture.exists("extra.txt", on: .right))
    }

    @Test func aFailedBatchStopsLaterBatches() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        // The source vanished after the compare: planning the copy fails before anything is written.
        let gone = try fixture.leftRoot.appending("sub").appending("changed.txt")
        try await fixture.leftDisk.delete(gone, recursive: false)
        let report = await run(plan)
        #expect(report.state.isFailed)
        #expect(report.completedBatches == 1)
        #expect(await fixture.exists("extra.txt", on: .right))
    }
}

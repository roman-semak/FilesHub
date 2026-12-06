import AppKit
import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Compare Folders through the window model: compare, filter, edit the plan, sync via the queue.
@MainActor
struct CompareModelTests {
    private let memory = InMemoryProvider()

    private func makeWindow() async throws -> DualPaneViewModel {
        for folder in ["/left", "/right", "/left/sub", "/right/sub"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/new.txt"), data: Data("new".utf8))
        try await memory.writeAll(VFSPath("/left/sub/same.txt"), data: Data("s".utf8))
        try await memory.writeAll(VFSPath("/right/sub/same.txt"), data: Data("s".utf8))
        try await memory.writeAll(VFSPath("/right/extra.txt"), data: Data("x".utf8))
        return try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test func comparesBothPanesAndFiltersSameEntries() async throws {
        let window = try await makeWindow()
        #expect(window.canCompareFolders)
        window.compareFolders()
        let session = try #require(window.compareSession)
        #expect(!window.canCompareFolders)
        #expect(session.leftTitle == "/left")
        session.compare()
        try await waitFor { session.phase == .compared }
        #expect(session.result?.summary.leftOnly == 1)
        #expect(session.result?.summary.rightOnly == 1)
        #expect(session.tree.map(\.name) == ["extra.txt", "new.txt"])
        session.showsDifferencesOnly = false
        #expect(session.tree.map(\.name) == ["extra.txt", "new.txt", "sub"])
        window.closeCompare()
        #expect(window.compareSession == nil)
    }

    @Test func planFollowsTheModeAndCanBeEdited() async throws {
        let window = try await makeWindow()
        window.compareFolders()
        let session = try #require(window.compareSession)
        session.compare()
        try await waitFor { session.phase == .compared }
        #expect(session.plan?.actions.map(\.path.description) == ["new.txt"])
        session.syncMode = .mirror
        #expect(session.plan?.actions.map(\.path.description) == ["new.txt", "extra.txt"])
        session.toggleIncluded([RelativePath(["extra.txt"])])
        #expect(session.plan?.totals.trash == 0)
        session.toggleIncluded([RelativePath(["extra.txt"])])
        #expect(session.plan?.totals.trash == 1)
        session.syncMode = .twoWay
        #expect(session.plan?.actions.allSatisfy { !$0.isDeletion } == true)
    }

    @Test func synchronizeRunsOnTheWindowQueueAndComparesAgain() async throws {
        let window = try await makeWindow()
        window.compareFolders()
        let session = try #require(window.compareSession)
        session.compare()
        try await waitFor { session.phase == .compared }
        session.syncMode = .mirror
        #expect(session.canSynchronize)
        session.synchronize()
        try await waitFor { session.syncMessage != nil && session.phase == .compared }
        #expect(session.result?.summary.differences == 0)
        #expect(window.operations.items.count == 2) // one copy, one Trash
        #expect(try await memory.readAll(VFSPath("/right/new.txt")) == Data("new".utf8))
        #expect(await (try? memory.stat(VFSPath("/right/extra.txt"))) == nil)
    }

    @Test func permanentDeletionNeedsConfirmation() async throws {
        _ = try await makeWindow() // creates the files
        let noTrash = FaultyProvider(base: memory, hiding: .trash)
        let session = try CompareModel(
            left: Location(memory, VFSPath("/left")),
            right: Location(noTrash, VFSPath("/right")),
            leftTitle: "L",
            rightTitle: "R",
            submit: SyncExecutor.direct(resolver: StopResolver())
        )
        session.compare()
        try await waitFor { session.phase == .compared }
        session.syncMode = .mirror
        #expect(session.plan?.hasPermanentDeletions == true)
        session.synchronize()
        #expect(session.confirmsPermanentDeletion)
        #expect(session.phase == .compared) // nothing ran yet
        #expect(await (try? memory.stat(VFSPath("/right/extra.txt"))) != nil)
    }
}

/// Answers every question with "stop".
private struct StopResolver: ConflictResolver {
    func resolve(_: Conflict) async -> ConflictDecision {
        ConflictDecision(.stop)
    }

    func resolve(_: ItemFailure) async -> FailureDecision {
        FailureDecision(.stop)
    }
}

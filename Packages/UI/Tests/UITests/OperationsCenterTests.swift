import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

@MainActor
struct OperationsCenterTests {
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

    private func makeConflict() async throws -> (InMemoryProvider, OperationRequest) {
        let memory = InMemoryProvider()
        for folder in ["/src", "/dst"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/src/a.txt"), data: Data("new".utf8))
        try await memory.writeAll(VFSPath("/dst/a.txt"), data: Data("old".utf8))
        let transfer = try Transfer(from: memory, items: [VFSPath("/src/a.txt")], to: memory, folder: VFSPath("/dst"))
        return (memory, .copy(transfer))
    }

    @Test func conflictBecomesAQuestionAndTheAnswerFinishesTheOperation() async throws {
        let (memory, request) = try await makeConflict()
        let center = OperationsCenter()
        var finished: [OperationItem] = []
        center.onFinished = { finished.append($0) }
        let id = await center.run(request, title: "Copy")
        try await waitFor { !center.questions.isEmpty }
        guard case let .conflict(conflict) = center.questions[0].kind else {
            Issue.record("expected a conflict")
            return
        }
        #expect(conflict.existing.name == "a.txt")
        center.answer(center.questions[0].id, with: ConflictDecision(.keepBoth))
        let result = await center.result(of: id)
        guard case .completed(skipped: 0) = result.state else {
            Issue.record("unexpected \(result.state)")
            return
        }
        try await waitFor { finished.count == 1 }
        #expect(center.questions.isEmpty)
        #expect(center.items.first?.title == "Copy")
        #expect(try await memory.readAll(VFSPath("/dst/a 2.txt")) == Data("new".utf8))
        center.clearFinished()
        #expect(center.items.isEmpty)
    }

    @Test func cancellingWhileAQuestionIsOpenClosesIt() async throws {
        let (memory, request) = try await makeConflict()
        let center = OperationsCenter()
        let id = await center.run(request, title: "Copy")
        try await waitFor { !center.questions.isEmpty }
        center.cancel(id)
        let result = await center.result(of: id)
        guard case .cancelled = result.state else {
            Issue.record("unexpected \(result.state)")
            return
        }
        try await waitFor { center.questions.isEmpty }
        #expect(try await memory.readAll(VFSPath("/dst/a.txt")) == Data("old".utf8))
    }

    @Test func failuresAreAskedAndFatalErrorsReported() async throws {
        let memory = InMemoryProvider()
        let center = OperationsCenter()
        try await memory.makeDirectory(VFSPath("/taken"))
        let mkdir = try await center.run(.makeDirectory(Location(memory, VFSPath("/taken"))), title: "New")
        try await waitFor { !center.questions.isEmpty }
        guard case .failure = center.questions[0].kind else {
            Issue.record("expected a failure question")
            return
        }
        center.answer(center.questions[0].id, with: FailureDecision(.skip))
        _ = await center.result(of: mkdir)

        let noTrash = FaultyProvider(base: memory, hiding: [.trash])
        let trash = try await center.run(.trash(noTrash, [VFSPath("/taken")]), title: "Trash")
        _ = await center.result(of: trash)
        try await waitFor { center.failureMessage != nil }
    }

    @Test func titlesDescribeTheRequest() throws {
        let memory = InMemoryProvider()
        let one = try Transfer(from: memory, items: [VFSPath("/a/x.txt")], to: memory, folder: VFSPath("/b"))
        let many = try Transfer(
            from: memory, items: [VFSPath("/a/x"), VFSPath("/a/y")], to: memory, folder: VFSPath("/b")
        )
        #expect(OperationTitle.make(for: .copy(one)) == "Copy “x.txt” to “b”")
        #expect(OperationTitle.make(for: .move(many)) == "Move 2 items to “b”")
        #expect(try OperationTitle.make(for: .trash(memory, [VFSPath("/a")])) == "Move “a” to Trash")
    }

    @Test func detailsDescribeProgress() {
        var item = OperationItem(id: UUID(), title: "x")
        item.state = .running
        item.progress.phase = .running
        item.progress.totalItems = 4
        item.progress.completedItems = 1
        #expect(OperationRowView.details(of: item) == "1 of 4 items")
        item.state = .completed(skipped: 2)
        #expect(OperationRowView.details(of: item) == "Done, 2 skipped")
    }
}

import AppKit
import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

@MainActor
private final class ScriptedQuitPrompt: QuitOperationsPrompting {
    var answer: OperationsQuitAnswer
    private(set) var asked: [[String]] = []

    init(_ answer: OperationsQuitAnswer) {
        self.answer = answer
    }

    func askAboutUnfinishedOperations(_ titles: [String]) async -> OperationsQuitAnswer {
        asked.append(titles)
        return answer
    }
}

/// What the quit sequence did, in order.
@MainActor
private final class Steps {
    var names: [String] = []
}

/// A move whose write is held by a fault.
private struct StuckMove {
    let source: InMemoryProvider
    let destination: InMemoryProvider
    let id: UUID
}

@MainActor
struct QuitCoordinatorTests {
    private func waitFor(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while await !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func quit(
        _ coordinator: QuitCoordinator,
        steps: Steps = Steps(),
        editors: Bool = true,
        remoteEdits: Bool = true
    ) async -> Bool {
        await coordinator.prepareToQuit(
            reviewEditors: {
                steps.names.append("editors")
                return editors
            },
            reviewRemoteEdits: {
                steps.names.append("remote edits")
                return remoteEdits
            },
            unmount: { steps.names.append("unmount") }
        )
    }

    /// A move between two providers, stuck while writing to the destination.
    private func startMove(
        in center: OperationsCenter,
        stuck effect: Fault.Effect = .hang
    ) async throws -> StuckMove {
        let source = InMemoryProvider()
        let destination = InMemoryProvider(id: ProviderID("other"))
        try await source.makeDirectory(VFSPath("/src"))
        try await destination.makeDirectory(VFSPath("/dst"))
        try await source.writeAll(VFSPath("/src/a.txt"), data: Data("abc".utf8))
        let faulty = FaultyProvider(base: destination, faults: [Fault(.writeChunk, effect: effect)])
        let transfer = try Transfer(from: source, items: [VFSPath("/src/a.txt")], to: faulty, folder: VFSPath("/dst"))
        let id = await center.run(.move(transfer), title: "Move a")
        try await waitFor { await faulty.callCount(.writeChunk) == 1 }
        return StuckMove(source: source, destination: destination, id: id)
    }

    @Test func findsRunningPausedAndQueuedOperationsOfEveryWindow() async throws {
        let registry = OperationsRegistry()
        let first = OperationsCenter(maxConcurrent: 1)
        let second = OperationsCenter()
        registry.register(first)
        registry.register(second)
        registry.register(first)
        #expect(await registry.unfinishedTitles().isEmpty)

        let running = try await startMove(in: first)
        let memory = InMemoryProvider()
        let queued = try await first.run(.makeDirectory(Location(memory, VFSPath("/q"))), title: "Queued")
        let paused = try await startMove(in: second)
        second.pause(paused.id)
        try await waitFor { second.items.first?.isPaused == true }
        #expect(await registry.unfinishedTitles() == ["Move a", "Queued", "Move a"])

        for id in [queued, running.id] {
            first.cancel(id)
            _ = await first.result(of: id)
        }
        second.cancel(paused.id)
        _ = await second.result(of: paused.id)
        #expect(await registry.unfinishedTitles().isEmpty)
    }

    @Test func seesOperationsOfAClosedWindow() async throws {
        let registry = OperationsRegistry()
        var window: OperationsCenter? = OperationsCenter()
        let center = try #require(window)
        registry.register(center)
        _ = try await startMove(in: center)
        weak let held = window
        window = nil
        #expect(await registry.unfinishedTitles() == ["Move a"])
        #expect(held != nil)
        await registry.shutDown(timeout: .seconds(5))
    }

    @Test func quitsWithoutAskingWhenNothingIsUnfinished() async {
        let registry = OperationsRegistry()
        registry.register(OperationsCenter())
        let prompt = ScriptedQuitPrompt(.keepRunning)
        let steps = Steps()
        #expect(await quit(QuitCoordinator(operations: registry, prompt: prompt), steps: steps))
        #expect(prompt.asked.isEmpty)
        #expect(steps.names == ["editors", "remote edits", "unmount"])
    }

    @Test func keepRunningLeavesTheOperationsAlone() async throws {
        let registry = OperationsRegistry()
        let center = OperationsCenter()
        registry.register(center)
        let move = try await startMove(in: center)
        let prompt = ScriptedQuitPrompt(.keepRunning)
        let steps = Steps()

        #expect(await !quit(QuitCoordinator(operations: registry, prompt: prompt), steps: steps))

        #expect(prompt.asked == [["Move a"]])
        #expect(steps.names == ["editors", "remote edits"], "disks stay mounted")
        #expect(await registry.unfinishedTitles() == ["Move a"])
        // The queue still works.
        let memory = InMemoryProvider()
        let next = try await center.run(.makeDirectory(Location(memory, VFSPath("/next"))), title: "Next")
        guard case .completed = await center.result(of: next).state else {
            Issue.record("the next operation didn't run")
            return
        }
        center.cancel(move.id)
        _ = await center.result(of: move.id)
    }

    /// The write ignores cancellation until the gate opens: quitting must wait for it, and only
    /// then unmount.
    @Test func quitAnywayCancelsAndWaitsForTheCleanUp() async throws {
        let registry = OperationsRegistry()
        let center = OperationsCenter()
        registry.register(center)
        let gate = FaultGate()
        let move = try await startMove(in: center, stuck: .hold(gate))
        let steps = Steps()
        let coordinator = QuitCoordinator(operations: registry, prompt: ScriptedQuitPrompt(.quitAnyway))

        let quitting = Task { await quit(coordinator, steps: steps) }
        try await waitFor { await gate.isCancelled }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!steps.names.contains("unmount"), "still cleaning up")

        await gate.open()
        #expect(await quitting.value)
        #expect(steps.names == ["editors", "remote edits", "unmount"])
        #expect(await registry.unfinishedTitles().isEmpty)
        guard case .cancelled = await center.result(of: move.id).state else {
            Issue.record("expected a cancelled move")
            return
        }
        #expect(try await move.source.readAll(VFSPath("/src/a.txt")) == Data("abc".utf8))
        #expect(try await move.destination.listAll(VFSPath("/dst")).isEmpty)
    }

    /// The gate stays closed, so only the time limit can let the app quit.
    @Test func aHungOperationDoesNotBlockQuittingForever() async throws {
        let registry = OperationsRegistry()
        let center = OperationsCenter()
        registry.register(center)
        let gate = FaultGate()
        let move = try await startMove(in: center, stuck: .hold(gate))
        let coordinator = QuitCoordinator(
            operations: registry, prompt: ScriptedQuitPrompt(.quitAnyway), timeout: .milliseconds(50)
        )

        #expect(await quit(coordinator))
        #expect(await registry.unfinishedTitles() == ["Move a"], "left behind")
        #expect(await !registry.shutDown(timeout: .milliseconds(50)))

        await gate.open()
        #expect(await registry.shutDown(timeout: .seconds(5)))
        _ = await center.result(of: move.id)
    }

    @Test(arguments: [(false, true), (true, false)])
    func cancellingAnEarlierCheckDoesNotTouchTheOperations(editors: Bool, remoteEdits: Bool) async throws {
        let registry = OperationsRegistry()
        let center = OperationsCenter()
        registry.register(center)
        let move = try await startMove(in: center)
        let prompt = ScriptedQuitPrompt(.quitAnyway)
        let steps = Steps()
        let coordinator = QuitCoordinator(operations: registry, prompt: prompt)

        #expect(await !quit(coordinator, steps: steps, editors: editors, remoteEdits: remoteEdits))

        #expect(prompt.asked.isEmpty)
        #expect(!steps.names.contains("unmount"))
        #expect(await registry.unfinishedTitles() == ["Move a"])
        center.cancel(move.id)
        _ = await center.result(of: move.id)
    }

    @Test func theAlertKeepsRunningByDefault() {
        let alert = AlertQuitOperationsPrompt.makeAlert(["A", "B", "C", "D", "E", "F", ""])
        #expect(alert.messageText == "7 file operations haven’t finished")
        #expect(alert.buttons.map(\.title) == ["Keep Running", "Quit Anyway"])
        #expect(alert.buttons.first?.keyEquivalent == "\r")
        #expect(alert.buttons.last?.hasDestructiveAction == true)
        #expect(alert.informativeText.contains("• E\n…and 2 more"))
        #expect(!alert.informativeText.contains("• F"))
    }
}

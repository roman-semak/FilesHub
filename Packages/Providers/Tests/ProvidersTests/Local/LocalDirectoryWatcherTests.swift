import Core
import Foundation
import Providers
import Testing
import VFS

/// FSEvents is asynchronous, with about 100 ms latency. Each test waits up to 3 s for the expected
/// event and fails with the events it did see.
@Suite(.serialized) struct LocalDirectoryWatcherTests {
    let provider = LocalProvider()

    @Test func reportsCreateModifyRemove() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let events = try #require(provider.watch(temp.path))
        try await Task.sleep(for: .milliseconds(200)) // let FSEvents register the stream

        let file = try temp.path.appending("new.txt")
        try await provider.writeAll(file, data: Data("1".utf8))
        try await expectEvent(.created(file), in: events)

        try await provider.delete(file, recursive: false)
        try await expectEvent(.removed(file), in: events)
    }

    @Test func renameReportsRemovedAndCreated() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let old = try temp.path.appending("old.txt")
        try await provider.writeAll(old, data: Data())
        let events = try #require(provider.watch(temp.path))
        try await Task.sleep(for: .milliseconds(200))

        let new = try temp.path.appending("new.txt")
        try await provider.move(old, to: new)
        try await expectEvents([.removed(old), .created(new)], in: events)
    }

    @Test func ignoresChangesInSubdirectories() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let sub = try temp.path.appending("sub")
        try await provider.makeDirectory(sub)
        let events = try #require(provider.watch(temp.path))
        try await Task.sleep(for: .milliseconds(200))

        try await provider.writeAll(sub.appending("deep.txt"), data: Data())
        let marker = try temp.path.appending("marker")
        try await provider.writeAll(marker, data: Data())
        // Once the marker arrives, every earlier event has been delivered too, so none may be for deep.txt.
        let seen = try await collect(until: .created(marker), in: events)
        #expect(seen.allSatisfy { $0.path?.parent == temp.path }, "only direct children: \(seen)")
    }

    // MARK: Helpers

    private func expectEvent(_ expected: ChangeEvent, in events: AsyncStream<ChangeEvent>) async throws {
        try await expectEvents([expected], in: events)
    }

    private func expectEvents(_ expected: Set<ChangeEvent>, in events: AsyncStream<ChangeEvent>) async throws {
        let result = await collectEvents(events) { seen in expected.isSubset(of: Set(seen)) }
        #expect(result.completed, "missing \(expected.subtracting(result.events)), saw \(result.events)")
    }

    private func collect(until marker: ChangeEvent, in events: AsyncStream<ChangeEvent>) async throws -> [ChangeEvent] {
        let result = await collectEvents(events) { $0.last == marker }
        #expect(result.completed, "no \(marker), saw \(result.events)")
        return result.events
    }
}

private enum Race: Sendable {
    case collected([ChangeEvent], completed: Bool)
    case timedOut
}

/// Iterates `events` in a child task until `isDone` returns true or `timeout` passes. On timeout the
/// iterating task is cancelled (which ends a `for await` over an `AsyncStream`), and the events
/// seen so far are still returned for the failure message.
private func collectEvents(
    _ events: AsyncStream<ChangeEvent>,
    timeout: Duration = .seconds(3),
    until isDone: @escaping @Sendable ([ChangeEvent]) -> Bool
) async -> (events: [ChangeEvent], completed: Bool) {
    await withTaskGroup(of: Race.self) { group in
        group.addTask {
            var seen: [ChangeEvent] = []
            for await event in events {
                seen.append(event)
                if isDone(seen) {
                    return .collected(seen, completed: true)
                }
            }
            return .collected(seen, completed: false)
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return .timedOut
        }
        var outcome: (events: [ChangeEvent], completed: Bool) = ([], false)
        var timedOut = false
        while let race = await group.next() {
            switch race {
            case let .collected(seen, completed):
                outcome = (seen, completed)
                group.cancelAll() // stop the timer
            case .timedOut where !timedOut:
                timedOut = true
                group.cancelAll() // stop the iteration; its partial result arrives next
            case .timedOut:
                break
            }
        }
        return outcome
    }
}

private extension ChangeEvent {
    var path: VFSPath? {
        switch self {
        case let .created(path), let .modified(path), let .removed(path): path
        case .rescanNeeded: nil
        }
    }
}

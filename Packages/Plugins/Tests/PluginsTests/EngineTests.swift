import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Plugins

/// Answers conflicts from a script and records them; "stop" when it runs out.
private actor RecordingResolver: ConflictResolver {
    private(set) var conflicts: [Conflict] = []
    private var answers: [ConflictDecision]

    init(answers: [ConflictDecision] = []) {
        self.answers = answers
    }

    func resolve(_ conflict: Conflict) -> ConflictDecision {
        conflicts.append(conflict)
        return answers.isEmpty ? ConflictDecision(.stop) : answers.removeFirst()
    }

    func resolve(_: ItemFailure) -> FailureDecision {
        FailureDecision(.stop)
    }
}

/// A plugin's operations reach the disk only through the operation engine.
struct EngineTests {
    private let memory = InMemoryProvider()

    private func prepare() async throws -> PluginTargets {
        for folder in ["/left", "/right"] where await (try? memory.stat(VFSPath(folder))) == nil {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        try await memory.writeAll(VFSPath("/left/b.txt"), data: Data("b".utf8))
        return try PluginTargets(
            active: .init(provider: memory, folder: VFSPath("/left")),
            other: .init(provider: memory, folder: VFSPath("/right"))
        )
    }

    private func runThroughEngine(
        _ script: String, resolver: RecordingResolver = RecordingResolver()
    ) async throws -> [OperationResult] {
        let targets = try await prepare()
        let runtime = try await TestPlugins.runtime(script: script)
        let result = try await runtime.run("run", context: TestPlugins.context)
        let requests = try PluginOperationPlanner.requests(for: result.actions, targets: targets)
        let queue = FileOperationQueue(maxConcurrent: 1, resolver: resolver)
        var results: [OperationResult] = []
        for request in requests {
            let id = await queue.enqueue(request)
            await results.append(queue.result(of: id))
        }
        return results
    }

    private func names(_ folder: String) async throws -> [String] {
        try await memory.listAll(VFSPath(folder)).map(\.name).sorted()
    }

    @Test func copyMkdirRenameAndTrashRunInTheEngine() async throws {
        let results = try await runThroughEngine("""
        dualpane.registerCommand("run", function (ctx) {
          dualpane.copy(ctx.selection);
          dualpane.mkdir("Made");
          dualpane.rename("b.txt", "c.txt");
          dualpane.trash("a.txt");
        });
        """)
        #expect(results.count == 4)
        for result in results {
            guard case .completed(skipped: 0) = result.state else {
                Issue.record("expected completed, got \(result.state)")
                continue
            }
        }
        #expect(try await names("/right") == ["a.txt", "b.txt"])
        #expect(try await names("/left") == ["Made", "c.txt"])
        // Trash, never a permanent delete.
        #expect(try await names(InMemoryProvider.trashFolder.string) == ["a.txt"])
    }

    @Test func conflictsGoToTheResolver() async throws {
        try await memory.makeDirectory(VFSPath("/right"))
        try await memory.writeAll(VFSPath("/right/a.txt"), data: Data("old".utf8))
        let resolver = RecordingResolver(answers: [ConflictDecision(.skip)])
        let results = try await runThroughEngine(
            #"dualpane.registerCommand("run", function () { dualpane.copy("a.txt"); });"#, resolver: resolver
        )
        #expect(results.count == 1)
        #expect(await resolver.conflicts.map(\.existing.name) == ["a.txt"])
        #expect(try await memory.readAll(VFSPath("/right/a.txt")) == Data("old".utf8))
    }

    @Test func trashWithoutATrashIsRefusedNotDeleted() throws {
        let noTrash = FaultyProvider(base: memory, hiding: .trash)
        let targets = try PluginTargets(
            active: .init(provider: noTrash, folder: VFSPath("/left")),
            other: .init(provider: memory, folder: VFSPath("/right"))
        )
        #expect(throws: PluginError.self) {
            try PluginOperationPlanner.requests(for: [.trash(items: ["a.txt"])], targets: targets)
        }
    }

    @Test func badPathsAndNamesFailBeforeAnythingIsSubmitted() throws {
        let targets = try PluginTargets(
            active: .init(provider: memory, folder: VFSPath("/left")),
            other: .init(provider: memory, folder: VFSPath("/right"))
        )
        let invalid: [[PluginAction]] = [
            [.makeDirectory(path: "ok"), .rename(path: "a.txt", newName: "x/y")],
            [.rename(path: "a.txt", newName: "..")],
            [.trash(items: ["/"])],
            [.makeDirectory(path: "  ")],
        ]
        for actions in invalid {
            #expect(throws: PluginError.self) {
                try PluginOperationPlanner.requests(for: actions, targets: targets)
            }
        }
        let requests = try PluginOperationPlanner.requests(
            for: [.copy(items: ["a.txt"], folder: "/"), .move(items: ["/left/b.txt"], folder: "sub")],
            targets: targets
        )
        guard case let .copy(copy) = requests[0], case let .move(move) = requests[1] else {
            Issue.record("expected copy and move")
            return
        }
        #expect(try copy.items == [VFSPath("/left/a.txt")])
        #expect(copy.folder == .root)
        #expect(try move.folder == VFSPath("/right/sub"))
    }
}

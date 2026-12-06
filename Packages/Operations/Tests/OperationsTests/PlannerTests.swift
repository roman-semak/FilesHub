import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Operations

struct PlannerTests {
    /// /src/{a.txt(3), dir/{b.txt(5), sub/}, link}, /dst/
    private func makeTree() async throws -> InMemoryProvider {
        let memory = InMemoryProvider()
        for folder in ["/src", "/src/dir", "/src/dir/sub", "/dst"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/src/a.txt"), data: Data("abc".utf8))
        try await memory.writeAll(VFSPath("/src/dir/b.txt"), data: Data("12345".utf8))
        return memory
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func describe(_ plan: Plan) -> [String] {
        plan.steps.map { step in
            switch step {
            case let .makeDirectory(target, _): "mkdir \(target)"
            case let .copyFile(source, target, remove): "\(remove ? "move" : "copy") \(source.path) → \(target)"
            case let .moveItem(source, target): "rename \(source.path) → \(target)"
            case let .removeDirectory(path): "rmdir \(path)"
            case let .removeSourceFile(path): "rm \(path)"
            case let .rename(source, target): "rename \(source.path) → \(target)"
            case let .renameCycle(moves): "ring \(moves.map(\.source.path.name))"
            case let .makeFile(path): "touch \(path)"
            case let .trash(item): "trash \(item.path)"
            case let .delete(item): "delete \(item.path)"
            case let .createArchive(job, members): "pack \(members.map(\.entryPath)) → \(job.target)"
            }
        }
    }

    @Test func copyWalksTreeFoldersFirst() async throws {
        let memory = try await makeTree()
        let other = InMemoryProvider(id: ProviderID("other"))
        try await other.makeDirectory(VFSPath("/dst"))
        let plan = try await Planner().plan(.copy(Transfer(
            from: memory,
            items: [VFSPath("/src")],
            to: other,
            folder: VFSPath("/dst")
        )))
        #expect(describe(plan) == [
            "mkdir /dst/src",
            "copy /src/a.txt → /dst/src/a.txt",
            "mkdir /dst/src/dir",
            "copy /src/dir/b.txt → /dst/src/dir/b.txt",
            "mkdir /dst/src/dir/sub",
        ])
        #expect(plan.totalItems == 5)
        #expect(plan.totalBytes == 8)
    }

    @Test func crossProviderMoveRemovesSourcesAfterContents() async throws {
        let memory = try await makeTree()
        let other = InMemoryProvider(id: ProviderID("other"))
        let plan = try await Planner().plan(.move(Transfer(
            from: memory,
            items: [VFSPath("/src/dir")],
            to: other,
            folder: .root
        )))
        #expect(describe(plan) == [
            "mkdir /dir",
            "move /src/dir/b.txt → /dir/b.txt",
            "mkdir /dir/sub",
            "rmdir /src/dir/sub",
            "rmdir /src/dir",
        ])
        #expect(plan.totalItems == 3, "rmdir steps are not items")
    }

    @Test func sameProviderMoveIsOneRenamePerItem() async throws {
        let memory = try await makeTree()
        let plan = try await Planner().plan(.move(Transfer(
            from: memory,
            items: [VFSPath("/src/dir"), VFSPath("/src/a.txt")],
            to: memory,
            folder: VFSPath("/dst")
        )))
        #expect(describe(plan) == ["rename /src/dir → /dst/dir", "rename /src/a.txt → /dst/a.txt"])
    }

    @Test func rejectsCopyIntoItselfBeforeWritingAnything() async throws {
        let memory = try await makeTree()
        for request in try [
            OperationRequest.copy(Transfer(
                from: memory,
                items: [VFSPath("/src")],
                to: memory,
                folder: VFSPath("/src/dir")
            )),
            .move(Transfer(from: memory, items: [VFSPath("/src")], to: memory, folder: VFSPath("/src"))),
        ] {
            await #expect {
                _ = try await Planner().plan(request)
            } throws: { error in
                if case OperationError.intoItself = error {
                    return true
                }
                return false
            }
        }
    }

    @Test func rejectsMoveToSameFolderAndBadNames() async throws {
        let memory = try await makeTree()
        await #expect(throws: OperationError.self) {
            _ = try await Planner().plan(.move(Transfer(
                from: memory, items: [VFSPath("/src/a.txt")], to: memory, folder: VFSPath("/src")
            )))
        }
        for name in ["", "a/b", ".", ".."] {
            await #expect(throws: OperationError.self) {
                _ = try await Planner().plan(.rename(Location(memory, VFSPath("/src/a.txt")), newName: name))
            }
        }
        await #expect(throws: OperationError.self) {
            _ = try await Planner().plan(.copy(Transfer(
                from: memory, items: [VFSPath("/src/a.txt"), VFSPath("/src/dir")], to: memory,
                folder: VFSPath("/dst"), targetName: "x"
            )))
        }
    }

    @Test func deleteIsPostOrder() async throws {
        let memory = try await makeTree()
        let plan = try await Planner().plan(.delete(memory, [VFSPath("/src/dir"), VFSPath("/src/a.txt")]))
        #expect(describe(plan) == [
            "delete /src/dir/b.txt",
            "delete /src/dir/sub",
            "delete /src/dir",
            "delete /src/a.txt",
        ])
    }

    @Test func missingSourceIsAProviderError() async throws {
        let memory = try await makeTree()
        await #expect(throws: OperationError.self) {
            _ = try await Planner().plan(.trash(memory, [VFSPath("/nope")]))
        }
    }

    @Test func cancellationStopsPlanning() async throws {
        let memory = InMemoryProvider()
        var folder = VFSPath.root
        for depth in 0 ..< 50 {
            folder = try folder.appending("d\(depth)")
            try await memory.makeDirectory(folder)
        }
        let hanging = FaultyProvider(base: memory, faults: [Fault(.list, after: 10, effect: .hang)])
        let task = Task {
            try await Planner().plan(.delete(hanging, [VFSPath("/d0")]))
        }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}

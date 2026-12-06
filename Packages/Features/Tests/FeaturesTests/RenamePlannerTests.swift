import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// Issue detection, and that running the preview's request gives exactly the previewed names.
struct RenamePlannerTests {
    private func files(_ names: [String], in folder: String = "/d") throws -> [FileItem] {
        try names.map { try FileItem(path: VFSPath("\(folder)/\($0)"), kind: .file) }
    }

    private func preview(
        _ names: [String],
        others: [String] = [],
        rules: RenameRules,
        forbidden: Set<Character> = RenamePlanner.localForbiddenCharacters
    ) throws -> RenamePreview {
        let items = try files(names)
        let siblings = try items + files(others)
        return RenamePlanner(rules: rules, forbiddenCharacters: forbidden).preview(of: items, siblings: siblings)
    }

    @Test func flagsEmptyInvalidAndTooLongNames() throws {
        let empty = try preview(["a"], rules: RenameRules(namePattern: " "))
        #expect(empty.rows[0].issues == [.emptyName])
        let dots = try preview(["a"], rules: RenameRules(namePattern: ".."))
        #expect(dots.rows[0].issues == [.reservedName])
        let colon = try preview(["a.txt"], rules: RenameRules(namePattern: "x:y\u{0}:"))
        #expect(colon.rows[0].issues == [.invalidCharacters(": NUL")])
        let remote = try preview(
            ["a.txt"],
            rules: RenameRules(namePattern: "x:y"),
            forbidden: RenamePlanner.remoteForbiddenCharacters
        )
        #expect(remote.rows[0].issues.isEmpty, "a colon is fine on a server")
        let long = try preview(["a"], rules: RenameRules(namePattern: String(repeating: "я", count: 128)))
        #expect(long.rows[0].issues == [.tooLong], "256 bytes")
        #expect(!long.canRename)
    }

    @Test func flagsDuplicatesInsideTheBatch() throws {
        let result = try preview(["a.txt", "b.txt", "c.txt"], rules: RenameRules(namePattern: "same"))
        #expect(result.rows.allSatisfy { $0.issues == [.duplicate] })
        let caseOnly = try preview(
            ["a.txt", "b.txt"],
            rules: RenameRules(replacement: TextReplacement(find: "b", replace: "A", caseSensitive: true))
        )
        #expect(caseOnly.rows.map(\.issues) == [[.duplicate], [.duplicate]], "a.txt and A.txt are one name on APFS")
    }

    @Test func flagsCollisionsWithItemsOutsideTheBatch() throws {
        let result = try preview(
            ["a.txt", "b.txt"],
            others: [".hidden.txt", "KEEP.txt"],
            rules: RenameRules(replacement: TextReplacement(find: "^a$", replace: "keep", mode: .regex))
        )
        #expect(result.rows[0].issues == [.collision])
        #expect(result.rows[1].issues == [.unchanged])
        #expect(!result.canRename)
    }

    @Test func caseOnlyRenameAndSwapsAreAllowed() throws {
        let upper = try preview(["a.txt"], rules: RenameRules(caseChange: .upper))
        #expect(upper.rows[0].newName == "A.txt")
        #expect(upper.rows[0].issues.isEmpty)
        #expect(upper.canRename)
        let swap = try preview(["1.txt", "2.txt"], rules: RenameRules(namePattern: "[C:2:-1]"))
        #expect(swap.rows.map(\.newName) == ["2.txt", "1.txt"])
        #expect(swap.rows.allSatisfy { $0.issues.isEmpty }, "taking each other's names is a swap, not a collision")
        #expect(swap.canRename)
    }

    @Test func unchangedRowsDontBlockButNothingToDoDisables() throws {
        let none = try preview(["a.txt", "b.txt"], rules: RenameRules())
        #expect(none.rows.allSatisfy { $0.issues == [.unchanged] })
        #expect(!none.canRename)
        #expect(none.request(on: InMemoryProvider()) == nil)
    }

    @Test func badRulesKeepOldNamesAndDisableRename() throws {
        let result = try preview(["a.txt"], rules: RenameRules(namePattern: "[Q]"))
        #expect(result.error == .unknownToken("[Q]"))
        #expect(result.rows[0].newName == "a.txt")
        #expect(!result.canRename)
    }

    // MARK: Preview == result

    @Test func runningThePreviewGivesThePreviewedNames() async throws {
        let memory = InMemoryProvider()
        for folder in ["/d", "/d/sub"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        let names = ["b.jpg", "a.jpg", "c.JPG", "notes.txt"]
        for name in names {
            try await memory.writeAll(VFSPath("/d/\(name)"), data: Data(name.utf8))
        }
        let items = try await memory.listAll(VFSPath("/d")).sorted { $0.name < $1.name }
        // Files and a folder (which has no extension), with a counter and a case change.
        let rules = RenameRules(
            namePattern: "photo_[C]",
            extensionPattern: "[E]",
            caseChange: .lower,
            scope: .ext,
            counter: CounterSettings(start: 1, step: 1, width: 2)
        )
        let preview = RenamePlanner(rules: rules).preview(of: items, siblings: items)
        #expect(preview.canRename)
        let request = try #require(preview.request(on: memory))
        let result = await OperationRunner(request, resolver: StopResolver()).run()
        guard case .completed(skipped: 0) = result.state else {
            Issue.record("rename failed: \(result.state)")
            return
        }
        let after = try await memory.listAll(VFSPath("/d")).map(\.name).sorted()
        #expect(after == preview.rows.map(\.newName).sorted())
        for row in preview.rows where row.item.kind == .file {
            let data = try await memory.readAll(VFSPath("/d/\(row.newName)"))
            #expect(String(decoding: data, as: UTF8.self) == row.item.name, "content followed its file")
        }
    }

    @Test func swapChainEndToEnd() async throws {
        let memory = InMemoryProvider()
        try await memory.makeDirectory(VFSPath("/d"))
        for name in ["1.txt", "2.txt", "3.txt"] {
            try await memory.writeAll(VFSPath("/d/\(name)"), data: Data(name.utf8))
        }
        let items = try files(["1.txt", "2.txt", "3.txt"])
        // Reverse the numbering: 1 ↔ 3, 2 stays.
        let rules = RenameRules(namePattern: "[C:3:-1]")
        let preview = RenamePlanner(rules: rules).preview(of: items, siblings: items)
        #expect(preview.rows.map(\.newName) == ["3.txt", "2.txt", "1.txt"])
        #expect(preview.rows[1].issues == [.unchanged])
        let request = try #require(preview.request(on: memory))
        _ = await OperationRunner(request, resolver: StopResolver()).run()
        for (name, content) in [("1.txt", "3.txt"), ("2.txt", "2.txt"), ("3.txt", "1.txt")] {
            let data = try await memory.readAll(VFSPath("/d/\(name)"))
            #expect(String(decoding: data, as: UTF8.self) == content)
        }
    }
}

/// Answers every question with "stop": these runs must not ask anything.
private struct StopResolver: ConflictResolver {
    func resolve(_: Conflict) async -> ConflictDecision {
        Issue.record("unexpected conflict")
        return ConflictDecision(.stop)
    }

    func resolve(_ failure: ItemFailure) async -> FailureDecision {
        Issue.record("unexpected failure: \(failure.error)")
        return FailureDecision(.stop)
    }
}

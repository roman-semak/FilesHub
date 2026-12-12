import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Renaming in place, driven through the window model (the field itself: `RenameFieldTests`).
@MainActor
struct RenameTests {
    private let provider = ScriptedProvider()

    /// A window on `/left` (a.txt, b.txt) with the cursor on b.txt, renaming not yet started.
    private func makeWindow() async throws -> DualPaneViewModel {
        try await provider.makeFolder("/left")
        try await provider.makeFolder("/right")
        try await provider.makeFile("/left/a.txt", size: 1)
        try await provider.makeFile("/left/b.txt", size: 2)
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: VFSPath("/left"), debounce: .milliseconds(10)),
            right: PaneViewModel(provider: provider, path: VFSPath("/right"))
        )
        window.start()
        await window.left.settle()
        await window.right.settle()
        let path = try VFSPath("/left/b.txt")
        window.left.userDidSelect([path], cursor: path)
        return window
    }

    private func startRename(_ window: DualPaneViewModel) throws -> RenameSession {
        window.perform(.rename, from: .left)
        return try #require(window.left.renaming)
    }

    private func names(in folder: String) async throws -> [String] {
        try await provider.base.listAll(VFSPath(folder)).map(\.name).sorted()
    }

    @Test func renameEditsInPlaceAndTurnsFileCommandsOff() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        #expect(window.prompt == nil, "no dialog")
        #expect(session.item.name == "b.txt")
        for command in [PaneCommand.trash, .copyToOtherPane, .rename, .open, .toggleHidden] {
            #expect(!window.isAvailable(command), "\(command) must not run while typing")
        }
        #expect(!window.isShowingPanes, "⌘Z goes to the text, ⌘K stays closed")

        window.left.endRename(session)
        #expect(window.isAvailable(.trash))
    }

    @Test func commitRenamesThroughTheOperationEngineAndIsUndoable() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        await window.commitRename(session, to: "c.txt", in: window.left)?.value

        #expect(window.left.renaming == nil)
        #expect(try await names(in: "/left") == ["a.txt", "c.txt"])
        #expect(window.history.undoTitle == "Rename “b.txt” to “c.txt”")
        await window.history.undo()
        #expect(try await names(in: "/left") == ["a.txt", "b.txt"])
    }

    @Test(arguments: ["b.txt", " b.txt ", "", "   "])
    func unchangedOrEmptyNameDoesNothing(name: String) async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        #expect(window.commitRename(session, to: name, in: window.left) == nil)
        #expect(window.left.renaming == nil)
        #expect(window.prompt == nil)
        #expect(window.operations.items.isEmpty)
    }

    @Test func cancelChangesNothing() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        #expect(window.left.endRename(session))
        #expect(window.commitRename(session, to: "c.txt", in: window.left) == nil, "too late after Escape")
        #expect(try await names(in: "/left") == ["a.txt", "b.txt"])
    }

    @Test(arguments: ["x/y", "..", "."])
    func invalidNameOpensTheDialogWithTheReason(name: String) async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        await window.commitRename(session, to: name, in: window.left)?.value

        guard case let .name(draft) = window.prompt else {
            Issue.record("expected the name dialog")
            return
        }
        #expect(draft.name == name, "the typed text is kept for correction")
        #expect(draft.error == OperationError.invalidName(name).localizedDescription)
        #expect(window.operations.items.isEmpty)
    }

    @Test func takenNameIsReportedAndNothingIsReplaced() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        let rename = window.commitRename(session, to: "a.txt", in: window.left)

        // The engine asks what to do about the failure, as it does for any operation.
        let deadline = ContinuousClock.now + .seconds(5)
        while window.operations.questions.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        let question = try #require(window.operations.questions.first)
        window.operations.answer(question.id, with: FailureDecision(.stop))
        await rename?.value
        #expect(try await provider.base.readAll(VFSPath("/left/a.txt")).count == 1)
        #expect(try await provider.base.readAll(VFSPath("/left/b.txt")).count == 2)
    }

    /// Someone else removes or renames the edited item: whatever is typed is thrown away.
    @Test(arguments: [true, false])
    func externalChangeToTheItemEndsEditingWithoutRenaming(isRename: Bool) async throws {
        let window = try await makeWindow()
        let session = try startRename(window)
        let old = try VFSPath("/left/b.txt")
        let new = try VFSPath("/left/z.txt")

        if isRename {
            try await provider.base.move(old, to: new)
        } else {
            try await provider.base.delete(old, recursive: false)
        }
        try provider.watchers.emit(.removed(old), in: VFSPath("/left"))
        try provider.watchers.emit(.created(new), in: VFSPath("/left"))
        try await window.left.waitForFlush()

        #expect(window.left.renaming == nil)
        #expect(window.commitRename(session, to: "typed.txt", in: window.left) == nil)
        #expect(try await names(in: "/left") == (isRename ? ["a.txt", "z.txt"] : ["a.txt"]))
        #expect(window.operations.items.isEmpty)
    }

    @Test func otherChangesKeepTheEditingGoing() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        try await provider.makeFile("/left/0.txt")
        try await provider.makeFile("/left/b.txt", size: 9)
        try provider.watchers.emit(.created(VFSPath("/left/0.txt")), in: VFSPath("/left"))
        try provider.watchers.emit(.modified(VFSPath("/left/b.txt")), in: VFSPath("/left"))
        try await window.left.waitForFlush()

        #expect(window.left.names == ["0.txt", "a.txt", "b.txt"])
        #expect(window.left.renaming == session)
    }

    @Test func leavingTheFolderDropsTheRename() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)

        window.left.goUp()

        #expect(window.left.renaming == nil)
        #expect(window.commitRename(session, to: "c.txt", in: window.left) == nil)
    }

    @Test func aRenameCommittedByClickingAnotherRowLeavesTheCursorThere() async throws {
        let window = try await makeWindow()
        let session = try startRename(window)
        let other = try VFSPath("/left/a.txt")
        window.left.userDidSelect([other], cursor: other)

        await window.commitRename(session, to: "c.txt", in: window.left)?.value
        window.left.reload()
        await window.left.settle()

        #expect(window.left.names == ["a.txt", "c.txt"])
        #expect(window.left.cursor == other)
    }

    @Test(arguments: [
        ("notes.txt", FileKind.file, 5),
        ("archive.tar.gz", .file, 11),
        ("README", .file, 6),
        (".gitignore", .file, 10),
        (".env.local", .file, 10),
        ("trailing.", .file, 9),
        ("Photos.backup", .directory, 13),
        ("звіт 📄.pdf", .file, 7),
    ])
    func theNameWithoutItsExtensionIsSelected(name: String, kind: FileKind, length: Int) throws {
        let item = try FileItem(path: VFSPath("/\(name)"), kind: kind)
        #expect(RenameSession.nameSelection(for: item) == NSRange(location: 0, length: length))
    }
}

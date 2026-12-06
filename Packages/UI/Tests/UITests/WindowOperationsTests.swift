import AppKit
import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// F5/F6, names, Trash, delete and the clipboard, driven through the window model.
@MainActor
struct WindowOperationsTests {
    private let memory = InMemoryProvider()

    private func makeWindow() async throws -> DualPaneViewModel {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        try await memory.writeAll(VFSPath("/left/b.txt"), data: Data("b".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        window.pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 2 && !window.right.isLoading }
        return window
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

    private func select(_ names: [String], in pane: PaneViewModel) throws {
        let paths = try Set(names.map { try pane.path.appending($0) })
        pane.userDidSelect(paths, cursor: paths.first)
    }

    /// Waits until `count` operations have finished (some start asynchronously).
    private func settle(_ window: DualPaneViewModel, finished count: Int = 1) async throws {
        try await waitFor { window.operations.items.count(where: { !$0.isActive }) >= count }
    }

    @Test func f5AsksForTheOtherPaneAndCopies() async throws {
        let window = try await makeWindow()
        try select(["a.txt", "b.txt"], in: window.left)
        window.perform(.copyToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(draft.destinationPath == "/right")
        #expect(draft.items.map(\.name) == ["a.txt", "b.txt"])
        #expect(OperationPromptSheet.transferTitle(draft) == "Copy 2 items to:")

        #expect(await window.confirmTransfer(draft, destination: "/right"))
        #expect(window.prompt == nil)
        try await settle(window)
        #expect(try await memory.listAll(VFSPath("/right")).map(\.name).sorted() == ["a.txt", "b.txt"])
    }

    @Test func singleItemCanBeRenamedOnTheWayAndBadFoldersAreRefused() async throws {
        let window = try await makeWindow()
        try select(["a.txt"], in: window.left)
        window.perform(.moveToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(await window.confirmTransfer(draft, destination: "/nowhere/x") == false)
        guard case let .transfer(failed) = window.prompt else {
            Issue.record("the prompt must stay open")
            return
        }
        #expect(failed.error != nil)
        #expect(failed.destinationPath == "/nowhere/x")

        #expect(await window.confirmTransfer(failed, destination: "/right/renamed.txt"))
        try await settle(window)
        #expect(try await memory.readAll(VFSPath("/right/renamed.txt")) == Data("a".utf8))
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/left/a.txt")) }
    }

    @Test func newFolderIsCreatedAndRevealed() async throws {
        let window = try await makeWindow()
        window.perform(.newFolder, from: .left)
        guard case let .name(draft) = window.prompt else {
            Issue.record("expected a name prompt")
            return
        }
        #expect(await window.confirmName(draft, name: "a/b") == false)
        guard case let .name(invalid) = window.prompt else {
            Issue.record("the prompt must stay open")
            return
        }
        #expect(invalid.error != nil)
        #expect(await window.confirmName(invalid, name: "Docs"))
        let created = try VFSPath("/left/Docs")
        try await waitFor { window.left.cursor == created }
        #expect(try await memory.stat(created).kind == .directory)
    }

    @Test func renameThroughThePrompt() async throws {
        let window = try await makeWindow()
        try select(["b.txt"], in: window.left)
        window.perform(.rename, from: .left)
        guard case let .name(draft) = window.prompt else {
            Issue.record("expected a name prompt")
            return
        }
        #expect(draft.name == "b.txt")
        #expect(await window.confirmName(draft, name: "c.txt"))
        try await waitFor { window.left.cursor == (try? VFSPath("/left/c.txt")) }
    }

    @Test func trashAndPermanentDelete() async throws {
        let window = try await makeWindow()
        try select(["a.txt"], in: window.left)
        window.perform(.trash, from: .left)
        #expect(window.prompt == nil, "Trash needs no confirmation")
        try await settle(window)
        #expect(try await memory.stat(VFSPath("/.Trash/a.txt")).kind == .file)

        try select(["b.txt"], in: window.left)
        window.perform(.deletePermanently, from: .left)
        guard case let .deletion(draft) = window.prompt else {
            Issue.record("permanent delete must be confirmed")
            return
        }
        #expect(!draft.trashUnavailable)
        #expect(OperationPromptSheet.deletionTitle(draft) == "Delete “b.txt” permanently?")
        await window.confirmDeletion(draft)
        try await settle(window, finished: 2)
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/left/b.txt")) }
    }

    @Test func trashWithoutATrashAsksToDeleteInstead() async throws {
        try await memory.makeDirectory(VFSPath("/x"))
        try await memory.writeAll(VFSPath("/x/f"), data: Data())
        let noTrash = FaultyProvider(base: memory, hiding: [.trash])
        let pane = try PaneViewModel(provider: noTrash, path: VFSPath("/x"))
        let window = DualPaneViewModel(left: pane, right: PaneViewModel(provider: noTrash, path: .root))
        window.start()
        try await waitFor { pane.snapshot.rows.count == 1 }
        try select(["f"], in: pane)
        window.perform(.trash, from: .left)
        guard case let .deletion(draft) = window.prompt else {
            Issue.record("expected a delete confirmation")
            return
        }
        #expect(draft.trashUnavailable)
        window.dismissPrompt()
        #expect(try await memory.stat(VFSPath("/x/f")).kind == .file, "nothing happens without confirmation")
    }

    @Test func copyAndPasteBetweenPanes() async throws {
        let window = try await makeWindow()
        try select(["a.txt"], in: window.left)
        window.perform(.copyItems, from: .left)
        #expect(try FilePasteboard.read(from: window.pasteboard) == .items(
            provider: memory.id,
            paths: [VFSPath("/left/a.txt")]
        ))
        window.perform(.paste, from: .right)
        try await settle(window)
        #expect(try await memory.readAll(VFSPath("/right/a.txt")) == Data("a".utf8))

        window.perform(.moveHere, from: .right)
        try await waitFor { !window.operations.questions.isEmpty }
        window.operations.answer(window.operations.questions[0].id, with: ConflictDecision(.skip))
        try await settle(window, finished: 2)
        #expect(try await memory.readAll(VFSPath("/left/a.txt")) == Data("a".utf8), "skipped: the source stays")
    }

    @Test func undoAndRedoAMoveAndANewFolder() async throws {
        let window = try await makeWindow()
        try select(["a.txt"], in: window.left)
        window.perform(.moveToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        await window.confirmTransfer(draft, destination: "/right")
        #expect(window.history.undoTitle == "Move “a.txt” to “right”")
        await window.history.undo()
        #expect(try await memory.readAll(VFSPath("/left/a.txt")) == Data("a".utf8))
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/right/a.txt")) }
        #expect(window.history.redoTitle != nil)
        await window.history.redo()
        #expect(try await memory.readAll(VFSPath("/right/a.txt")) == Data("a".utf8))

        window.perform(.newFolder, from: .left)
        guard case let .name(name) = window.prompt else {
            Issue.record("expected a name prompt")
            return
        }
        await window.confirmName(name, name: "Made")
        #expect(window.history.redoTitle == nil, "a new operation clears redo")
        await window.history.undo()
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/left/Made")) }
        #expect(try await memory.stat(VFSPath("/.Trash/Made")).kind == .directory, "undo trashes, never deletes")
    }

    @Test func fileURLsFromOtherAppsUseTheFileURLProvider() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects([NSURL(fileURLWithPath: "/tmp/x.txt")])
        #expect(try FilePasteboard.read(from: pasteboard) == .fileURLs([VFSPath("/tmp/x.txt")]))
    }

    @Test func fileOperationKeys() {
        let keys: [PaneCommand: [(UInt16, NSEvent.ModifierFlags)]] = [
            .copyToOtherPane: [(96, [])], .moveToOtherPane: [(97, [])], .rename: [(97, [.shift])],
            .newFolder: [(98, []), (45, [.command, .shift])], .trash: [(100, []), (51, [.command])],
            .deletePermanently: [(100, [.shift]), (51, [.command, .option])], .moveHere: [(9, [.command, .option])],
        ]
        for (command, presses) in keys {
            for (code, modifiers) in presses {
                // F-keys arrive with the .function flag; it must not matter.
                #expect(Keymap.standard.paneCommand(keyCode: code, modifiers: modifiers.union(.function)) == command)
            }
        }
    }
}

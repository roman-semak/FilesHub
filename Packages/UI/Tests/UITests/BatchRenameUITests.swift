import AppKit
import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Batch Rename through the window: sheet, preview, run, report and undo.
@MainActor
struct BatchRenameUITests {
    private let memory = InMemoryProvider()

    private func makeWindow(files: [String] = ["a.txt", "b.txt", "c.txt"]) async throws -> DualPaneViewModel {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for name in files {
            try await memory.writeAll(VFSPath("/left/\(name)"), data: Data(name.utf8))
        }
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        window.start()
        let visible = files.count { !$0.hasPrefix(".") }
        try await waitFor { window.left.snapshot.rows.count == visible && !window.right.isLoading }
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

    private func openSheet(_ window: DualPaneViewModel) async throws -> BatchRenameModel {
        window.perform(.batchRename, from: .left)
        let model = try #require(window.batchRename)
        try await waitFor { !model.isLoading }
        return model
    }

    private func names() async throws -> [String] {
        try await memory.listAll(VFSPath("/left")).map(\.name).sorted()
    }

    @Test func withoutSelectionTheWholeFolderIsRenamedAndUndoneInOneStep() async throws {
        let window = try await makeWindow()
        let model = try await openSheet(window)
        #expect(model.items.map(\.name) == ["a.txt", "b.txt", "c.txt"])
        #expect(!model.canRename, "nothing changes yet")

        model.rules.namePattern = "photo_[C]"
        model.rules.counter.width = 2
        #expect(!model.canRename, "the preview is stale until it is recomputed")
        await model.updatePreview()
        #expect(model.preview.rows.map(\.newName) == ["photo_01.txt", "photo_02.txt", "photo_03.txt"])
        #expect(model.canRename)

        await window.confirmBatchRename(model)
        #expect(window.batchRename == nil)
        #expect(try await names() == ["photo_01.txt", "photo_02.txt", "photo_03.txt"])
        #expect(window.history.undoTitle == "Rename 3 items")
        #expect(window.operations.failureMessage == nil)

        await window.history.undo()
        #expect(try await names() == ["a.txt", "b.txt", "c.txt"])
        await window.history.redo()
        #expect(try await names() == ["photo_01.txt", "photo_02.txt", "photo_03.txt"])
    }

    @Test func selectionLimitsTheBatchAndCollisionsBlockRename() async throws {
        let window = try await makeWindow()
        let paths = try Set(["a.txt", "b.txt"].map { try VFSPath("/left/\($0)") })
        window.left.userDidSelect(paths, cursor: paths.first)
        let model = try await openSheet(window)
        #expect(model.items.map(\.name) == ["a.txt", "b.txt"])

        model.rules.replacement = TextReplacement(find: "^a$", replace: "c", mode: .regex)
        await model.updatePreview()
        #expect(model.preview.rows[0].issues == [.collision], "c.txt exists and isn't renamed")
        #expect(!model.canRename)
        await window.confirmBatchRename(model)
        #expect(window.batchRename != nil, "a blocked preview never runs")
        #expect(try await names() == ["a.txt", "b.txt", "c.txt"])

        window.dismissBatchRename()
        #expect(window.batchRename == nil)
    }

    @Test func hiddenFilesCountAsTaken() async throws {
        let window = try await makeWindow(files: ["a.txt", ".b.txt"])
        // The pane hides dotfiles; the sheet lists the folder itself.
        let model = try await openSheet(window)
        #expect(model.items.map(\.name) == ["a.txt"])
        model.rules.namePattern = ".b"
        await model.updatePreview()
        #expect(model.preview.rows[0].issues == [.collision])
    }

    @Test func reportListsWhatWasRenamedWhenStopped() throws {
        let journal = try [JournalEntry.moved(from: VFSPath("/d/a"), to: VFSPath("/d/x"))]
        #expect(BatchRenameReport.message(state: .cancelled, journal: journal, planned: 3)
            == "Renamed 1 of 3 items.\na → x")
        #expect(BatchRenameReport.message(state: .completed(skipped: 0), journal: journal, planned: 1) == nil)
    }

    @Test func commandIsKeyboardReachableAndNeedsRename() {
        #expect(Keymap.standard.paneCommand(keyCode: 46, modifiers: [.control]) == .batchRename)
        #expect(PaneCommand.batchRename.isWindowCommand)
        #expect(PaneCommand.batchRename.isSupported(active: [.move], other: [], sameProvider: true))
        #expect(!PaneCommand.batchRename.isSupported(active: [.write], other: [], sameProvider: true))
    }
}

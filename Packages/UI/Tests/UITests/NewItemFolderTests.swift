import AppKit
import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// New Folder and New File go inside a selected folder, and into the shown folder otherwise.
@MainActor
struct NewItemFolderTests {
    private let memory = InMemoryProvider()

    private func makeWindow() async throws -> DualPaneViewModel {
        for folder in ["/left", "/left/docs", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        window.pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 2 && !window.right.isLoading }
        return window
    }

    private func select(_ name: String?, in window: DualPaneViewModel) throws {
        guard let name else {
            window.left.userDidSelect([], cursor: nil)
            return
        }
        let path = try VFSPath("/left/\(name)")
        window.left.userDidSelect([path], cursor: path)
    }

    private func draft(of window: DualPaneViewModel) throws -> NameDraft {
        guard case let .name(draft)? = window.prompt else {
            throw TestFailure("no name prompt")
        }
        return draft
    }

    private struct TestFailure: Error {
        let message: String
        init(_ message: String) {
            self.message = message
        }
    }

    @Test func aSelectedFolderGetsTheNewFolderInsideIt() async throws {
        let window = try await makeWindow()
        try select("docs", in: window)
        window.perform(.newFolder, from: .left)
        let draft = try draft(of: window)
        #expect(draft.folder.string == "/left/docs")
        #expect(await window.confirmName(draft, name: "inner"))
        let docs = try VFSPath("/left/docs")
        try await waitFor { window.left.expandedPaths.contains(docs) }
        #expect(try await memory.stat(VFSPath("/left/docs/inner")).kind == .directory)
    }

    @Test func aSelectedFolderGetsTheNewFileInsideIt() async throws {
        let window = try await makeWindow()
        try select("docs", in: window)
        window.perform(.newFile, from: .left)
        let draft = try draft(of: window)
        #expect(draft.folder.string == "/left/docs")
        #expect(await window.confirmName(draft, name: "note.txt"))
        #expect(try await memory.stat(VFSPath("/left/docs/note.txt")).kind == .file)
    }

    @Test func aFileOrNothingSelectedMeansTheShownFolder() async throws {
        let window = try await makeWindow()
        try select("a.txt", in: window)
        window.perform(.newFolder, from: .left)
        #expect(try draft(of: window).folder.string == "/left")
        window.prompt = nil
        try select(nil, in: window)
        window.perform(.newFolder, from: .left)
        #expect(try draft(of: window).folder.string == "/left")
    }

    @Test func severalSelectedRowsMeanTheShownFolder() async throws {
        let window = try await makeWindow()
        let both = try Set(["docs", "a.txt"].map { try VFSPath("/left/\($0)") })
        try window.left.userDidSelect(both, cursor: VFSPath("/left/docs"))
        window.perform(.newFolder, from: .left)
        #expect(try draft(of: window).folder.string == "/left")
    }

    @Test func theTitleSaysWhereTheItemGoes() async throws {
        let window = try await makeWindow()
        try select("docs", in: window)
        #expect(MenuItems.title(of: .pane(.newFolder), model: window).contains("docs"))
        #expect(MenuItems.title(of: .pane(.newFile), model: window).contains("docs"))
        try select("a.txt", in: window)
        #expect(MenuItems.title(of: .pane(.newFolder), model: window) == PaneCommand.newFolder.info.title)
        #expect(MenuItems.title(of: .pane(.newFile), model: window) == PaneCommand.newFile.info.title)
    }

    @Test func renamingDoesNotExpandAnything() async throws {
        let window = try await makeWindow()
        try select("a.txt", in: window)
        window.perform(.rename, from: .left)
        #expect(window.left.expandedPaths.isEmpty)
    }
}

import AppKit
import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// "Show All in Pane": search results as a read-only folder, and the commands that act on them.
@MainActor
struct SearchResultsPaneTests {
    private let memory = InMemoryProvider(batchSize: 2)

    /// /left: a.txt, sub/needle.txt, sub/.hidden-needle.txt   /right: (empty)
    private func makeWindow() async throws -> DualPaneViewModel {
        for folder in ["/left", "/left/sub", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for file in ["/left/a.txt", "/left/sub/needle.txt", "/left/sub/.hidden-needle.txt"] {
            try await memory.writeAll(VFSPath(file), data: Data("hello".utf8))
        }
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

    /// Searches "needle" below /left (two files, one hidden) and shows the results in the left pane.
    private func showResults(in window: DualPaneViewModel) async throws -> PaneViewModel {
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.name = "needle"
        search.form.includesHidden = true
        search.start()
        try await waitFor { search.phase == .finished }
        #expect(search.hits.count == 2)
        window.perform(.showSearchResults)
        let results = window.left
        try await waitFor { !results.isLoading && results.snapshot.rows.count == 2 }
        return results
    }

    private func select(_ name: String, in pane: PaneViewModel) throws {
        let item = try #require(pane.snapshot.rows.first { $0.name == name })
        pane.userDidSelect([item.path], cursor: item.path)
    }

    /// Waits until `count` operations have finished (some start asynchronously).
    private func settle(_ window: DualPaneViewModel, finished count: Int = 1) async throws {
        try await waitFor { window.operations.items.count(where: { !$0.isActive }) >= count }
    }

    // MARK: Showing

    @Test func resultsReplaceTheActivePaneWithAFlatLabelledFolder() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        #expect(!window.isSearchShown)
        #expect(results.isResultsList)
        #expect(results.locationName == "Search: needle")
        #expect(results.path == .root)
        #expect(
            Set(results.snapshot.rows.map(\.name)) == ["needle.txt", ".hidden-needle.txt"],
            "hidden results are shown"
        )
        #expect(try results.snapshot.rows.first { $0.name == "needle.txt" }?.path.parent == VFSPath("/left/sub"))
        #expect(results.operationProvider.id == memory.id)
        #expect(!window.right.isResultsList)
    }

    @Test func backspaceAndBackReturnToThePreviousFolder() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        results.perform(.goUp) // Backspace
        try await waitFor { window.left !== results && !window.left.isLoading }
        #expect(!window.left.isResultsList)
        #expect(try window.left.path == VFSPath("/left"))
        #expect(window.left.snapshot.rows.count == 2)

        let again = try await showResults(in: window)
        again.perform(.back) // ⌘[: a results pane has no history, so it returns too
        try await waitFor { window.left !== again && !window.left.isLoading }
        #expect(try window.left.path == VFSPath("/left"))
    }

    @Test func openingAFolderResultLeavesTheResultsForThatFolder() async throws {
        let window = try await makeWindow()
        try await memory.makeDirectory(VFSPath("/left/needle-folder"))
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.name = "needle-folder"
        search.start()
        try await waitFor { search.phase == .finished && search.hits.count == 1 }
        window.perform(.showSearchResults)
        let results = window.left
        try await waitFor { results.snapshot.rows.count == 1 }
        results.open(results.snapshot.rows[0])
        try await waitFor { window.left !== results && !window.left.isLoading }
        #expect(try window.left.path == VFSPath("/left/needle-folder"))
        #expect(!window.left.isResultsList)
    }

    @Test func revealFromTheSearchWindowLeavesTheResultsForTheHitsFolder() async throws {
        let window = try await makeWindow()
        _ = try await showResults(in: window)
        window.showSearch()
        let hit = try #require(window.searchModel?.hits.first { $0.item.name == ".hidden-needle.txt" })
        window.reveal(hit)
        try await waitFor { !window.left.isResultsList && window.left.cursor == hit.item.path }
        #expect(try window.left.path == VFSPath("/left/sub"))
        #expect(window.left.showsHidden, "a hidden hit needs hidden files shown")
    }

    // MARK: Read-only folder, real files

    @Test func theFolderIsReadOnlyButItsItemsCanBeActedOn() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try select("needle.txt", in: results)
        for command in [PaneCommand.newFolder, .newFile, .paste, .moveHere, .batchRename] {
            #expect(!window.canPerform(command, from: .left), "\(command) writes into the results")
        }
        for command in [PaneCommand.copyToOtherPane, .moveToOtherPane, .trash, .deletePermanently, .rename] {
            #expect(window.canPerform(command, from: .left), "\(command) acts on the real files")
        }
        // The other pane can't be the destination of anything *into* the results either.
        window.activate(.right)
        #expect(!window.canPerform(.copyToOtherPane, from: .right))
        // Dropping or pasting into the results pane is refused.
        let content = try FilePasteboard.Content.items(provider: memory.id, paths: [VFSPath("/left/a.txt")])
        #expect(!window.drop(content, into: .root, on: .left, isMove: false))
    }

    @Test func f5CopiesTheRealFileNotAVirtualOne() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try select("needle.txt", in: results)
        window.perform(.copyToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(draft.source.id == memory.id, "the source is the searched file system")
        #expect(try draft.items.map(\.path) == [VFSPath("/left/sub/needle.txt")])
        #expect(await window.confirmTransfer(draft, destination: "/right"))
        try await settle(window)
        #expect(try await memory.readAll(VFSPath("/right/needle.txt")) == Data("hello".utf8))
        #expect(try await memory.stat(VFSPath("/left/sub/needle.txt")).kind == .file, "a copy keeps the original")
    }

    @Test func f6MovesAndF8TrashesTheRealFiles() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try select("needle.txt", in: results)
        window.perform(.moveToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(await window.confirmTransfer(draft, destination: "/right"))
        try await settle(window)
        #expect(try await memory.readAll(VFSPath("/right/needle.txt")) == Data("hello".utf8))
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/left/sub/needle.txt")) }

        try select(".hidden-needle.txt", in: results)
        window.perform(.trash, from: .left)
        try await settle(window, finished: 2)
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/left/sub/.hidden-needle.txt")) }
        // The pane re-lists after an operation, and the results that are gone leave the list.
        try await waitFor { results.snapshot.rows.isEmpty }
    }

    @Test func renameWorksOnTheRealFile() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try select("needle.txt", in: results)
        window.perform(.rename, from: .left)
        guard case let .name(draft) = window.prompt else {
            Issue.record("expected a name prompt")
            return
        }
        #expect(draft.provider.id == memory.id)
        #expect(try draft.folder == VFSPath("/left/sub"))
        #expect(await window.confirmName(draft, name: "thread.txt"))
        try await waitFor { window.operations.items.count(where: { !$0.isActive }) >= 1 }
        #expect(try await memory.readAll(VFSPath("/left/sub/thread.txt")) == Data("hello".utf8))
    }

    @Test func viewerOpensTheRealFile() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try select("needle.txt", in: results)
        window.perform(.view, from: .left)
        let viewer = try #require(window.viewers.models.first)
        #expect(viewer.provider.id == memory.id)
        #expect(try viewer.path == VFSPath("/left/sub/needle.txt"))
    }

    @Test func resultsThatDisappearAreDroppedOnReloadAndFailGracefully() async throws {
        let window = try await makeWindow()
        let results = try await showResults(in: window)
        try await memory.delete(VFSPath("/left/sub/needle.txt"), recursive: false)
        results.reload()
        try await waitFor { results.snapshot.rows.count == 1 }
        #expect(results.snapshot.rows.map(\.name) == [".hidden-needle.txt"])
        #expect(results.error == nil)
        // Acting on a file that has just gone ends in an operation error, not a crash.
        let ghost = try FileItem(path: VFSPath("/left/sub/needle.txt"), kind: .file)
        await #expect(throws: VFSError.self) { _ = try await results.provider.stat(ghost.path) }
    }

    // MARK: Command

    @Test func commandIsInThePaletteKeymapAndMenuAndNeedsResults() async throws {
        let window = try await makeWindow()
        let id = KeymapCommand.window(.showSearchResults).id
        #expect(id == "window.showSearchResults")
        #expect(Keymap.standard.menuShortcut(for: .window(.showSearchResults))?.displayString == "⇧⌘↩")
        #expect(MenuLayout.all.flatMap(\.self).contains(.window(.showSearchResults)))
        var descriptor = CommandRegistry.descriptors(for: window).first { $0.id == id }
        #expect(descriptor?.title == "Show Search Results in Pane")
        #expect(descriptor?.isEnabled == false, "no results yet")
        #expect(!window.canShowSearchResults)

        _ = try await showResults(in: window)
        descriptor = CommandRegistry.descriptors(for: window).first { $0.id == id }
        #expect(descriptor?.isEnabled == true)
        #expect(window.canShowSearchResults)
    }

    @Test func commandIsOffWhileSearchingOrWithoutHits() async throws {
        let window = try await makeWindow()
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.name = "no-such-file"
        search.start()
        try await waitFor { search.phase == .finished }
        #expect(search.hits.isEmpty)
        #expect(!window.canShowSearchResults)
        window.perform(.showSearchResults) // beeps, changes nothing
        #expect(!window.left.isResultsList)
        #expect(window.isSearchShown)
    }

    @Test func titleFallsBackWhenTheQueryHasNoPattern() {
        #expect(DualPaneViewModel.title(of: nil) == "Search results")
        #expect(DualPaneViewModel.title(of: SearchQuery(root: .root)) == "Search results")
        #expect(DualPaneViewModel.title(of: SearchQuery(root: .root, content: ContentPattern("x"))) == "Search: “x”")
    }
}

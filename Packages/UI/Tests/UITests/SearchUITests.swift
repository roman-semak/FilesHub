import AppKit
import Core
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// The search window model, its form and revealing results in panes.
@MainActor
struct SearchUITests {
    private let memory = InMemoryProvider(batchSize: 2)

    private func makeWindow() async throws -> DualPaneViewModel {
        for folder in ["/left", "/left/sub", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for file in ["/left/a.txt", "/left/sub/needle.txt", "/left/sub/.secret.txt", "/right/needle.md"] {
            try await memory.writeAll(VFSPath(file), data: Data("hello needle".utf8))
        }
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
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

    @Test func searchCommandOpensSearchForTheActivePane() async throws {
        let window = try await makeWindow()
        #expect(Keymap.standard.paneCommand(keyCode: 98, modifiers: .option) == .search)
        #expect(Keymap.standard.paneCommand(keyCode: 98, modifiers: []) == .newFolder)
        window.activate(.right)
        window.perform(.search, from: .right)
        #expect(window.isSearchShown)
        #expect(try window.searchModel?.root == VFSPath("/right"))
        window.closeSearch()
        #expect(!window.isSearchShown)
    }

    @Test func resultsStreamIntoTheModel() async throws {
        let window = try await makeWindow()
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.content = "NEEDLE"
        search.start()
        try await waitFor { search.phase == .finished }
        #expect(search.engine == .traversal)
        #expect(search.fallback == nil)
        #expect(Set(search.hits.map(\.item.name)) == ["a.txt", "needle.txt"])
        #expect(search.hits.allSatisfy { $0.content?.lineNumber == 1 })
    }

    @Test func invalidPatternShowsAnError() async throws {
        let window = try await makeWindow()
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.name = "("
        search.form.nameMode = .regex
        search.start()
        try await waitFor {
            if case .failed = search.phase {
                return true
            }
            return false
        }
    }

    @Test func stopKeepsResultsAndRetargetClearsThem() async throws {
        let window = try await makeWindow()
        window.showSearch()
        let search = try #require(window.searchModel)
        search.start()
        search.stop()
        #expect(search.phase == .stopped || search.phase == .finished)
        let run = search.runID
        try search.retarget(provider: memory, root: VFSPath("/left"))
        #expect(search.runID == run) // same place: nothing changes
        try search.retarget(provider: memory, root: VFSPath("/right"))
        #expect(search.hits.isEmpty)
        #expect(search.phase == .idle)
    }

    @Test func revealNavigatesAndSelects() async throws {
        let window = try await makeWindow()
        window.showSearch()
        let search = try #require(window.searchModel)
        search.form.name = "needle"
        search.form.includesHidden = true
        search.start()
        try await waitFor { search.phase == .finished }
        let hit = try #require(search.hits.first { $0.item.name == "needle.txt" })
        window.reveal(hit)
        #expect(!window.isSearchShown)
        try await waitFor { window.left.cursor == hit.item.path }
        #expect(try window.left.path == VFSPath("/left/sub"))
        #expect(window.left.selectedPaths == [hit.item.path])
    }

    @Test func revealHiddenItemShowsHiddenFiles() async throws {
        let window = try await makeWindow()
        try window.left.navigate(to: VFSPath("/left/sub"))
        try await waitFor { window.left.snapshot.rows.count == 1 }
        window.showSearch()
        let item = try FileItem(path: VFSPath("/left/sub/.secret.txt"), kind: .file)
        window.searchModel?.selection = item.path
        window.reveal(SearchHit(item: item))
        #expect(window.left.showsHidden)
        try await waitFor { window.left.cursor == item.path }
    }

    @Test func formBuildsTheQuery() throws {
        var form = SearchForm()
        form.name = "*.swift"
        form.nameMode = .glob
        form.minSizeKB = 2
        form.maxDepth = 0
        form.excluded = "build; .git"
        form.modifiedWithin = .day
        form.usesSpotlight = false
        let now = Date(timeIntervalSince1970: 1_000_000)
        let query = try form.query(root: VFSPath("/p"), now: now)
        #expect(query.name == NamePattern("*.swift", mode: .glob))
        #expect(query.content == nil)
        #expect(query.filters.minSize == 2048)
        #expect(query.filters.maxDepth == 1)
        #expect(query.filters.excludedNames == ["build", " .git"])
        #expect(query.filters.modifiedAfter == now - 86400)
        #expect(!query.allowsIndex)
    }

    @Test func resultsTableAppendsRows() throws {
        let coordinator = SearchResultsTable.Coordinator()
        let table = SearchResultsTable.Coordinator.makeTableView()
        coordinator.attach(table)
        let hits = try (0 ..< 5).map { try SearchHit(item: FileItem(path: VFSPath("/r/d/f\($0)"), kind: .file)) }
        func view(_ rows: ArraySlice<SearchHit>, run: Int) throws -> SearchResultsTable {
            try SearchResultsTable(
                hits: Array(rows),
                runID: run,
                root: VFSPath("/r"),
                selection: nil,
                onSelect: { _ in },
                onReveal: { _ in }
            )
        }
        try coordinator.update(from: view(hits[0 ..< 2], run: 1))
        try coordinator.update(from: view(hits[0 ..< 5], run: 1))
        #expect(table.numberOfRows == 5)
        try coordinator.update(from: view(hits[0 ..< 1], run: 2))
        #expect(table.numberOfRows == 1)
        #expect(try SearchResultsTable.Coordinator.folder(of: VFSPath("/r/d/f"), below: VFSPath("/r")) == "d")
        #expect(try SearchResultsTable.Coordinator.folder(of: VFSPath("/r/f"), below: VFSPath("/r")) == ".")
    }
}

import AppKit
import Core
import Testing
@testable import UI

@MainActor
struct TreeModeTests {
    private func makeTree() async throws -> ScriptedProvider {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        try await provider.makeFile("/a/a1")
        try await provider.makeFolder("/a/sub")
        try await provider.makeFile("/a/sub/deep")
        try await provider.makeFile("/a/.hidden")
        try await provider.makeFolder("/b")
        try await provider.makeFile("/z")
        return provider
    }

    private func paths(_ model: PaneViewModel) -> [String] {
        model.snapshot.rows.map(\.path.string)
    }

    @Test func expandSplicesSortedChildrenAndCollapseRemovesThem() async throws {
        let provider = try await makeTree()
        let model = PaneViewModel(provider: provider, path: .root)
        model.start()
        await model.settle()
        #expect(paths(model) == ["/a", "/b", "/z"])

        try model.expand(VFSPath("/a"))
        try await waitUntil { paths(model).count == 5 }
        #expect(paths(model) == ["/a", "/a/sub", "/a/a1", "/b", "/z"], "folders first, hidden files filtered")
        guard case .incremental = model.snapshot.diff else {
            Issue.record("expanding should insert rows, not reload: \(model.snapshot.diff)")
            return
        }

        try model.expand(VFSPath("/a/sub"))
        try await waitUntil { paths(model).count == 6 }
        #expect(paths(model) == ["/a", "/a/sub", "/a/sub/deep", "/a/a1", "/b", "/z"])

        // ← on a nested row jumps to its folder; ← again collapses it.
        try model.userDidSelect([VFSPath("/a/sub/deep")], cursor: VFSPath("/a/sub/deep"))
        model.perform(.collapse)
        #expect(model.cursor?.string == "/a/sub")
        model.perform(.collapse)
        try await waitUntil { paths(model).count == 5 }
        #expect(try !model.expandedPaths.contains(VFSPath("/a/sub")))

        // Collapsing the outer folder drops everything inside and moves the cursor up to it.
        try model.userDidSelect([VFSPath("/a/a1")], cursor: VFSPath("/a/a1"))
        try model.collapse(VFSPath("/a"))
        try await waitUntil { paths(model).count == 3 }
        #expect(model.cursor?.string == "/a")
        #expect(model.expandedPaths.isEmpty)
    }

    @Test func expandedChildrenFollowWatcherAndSortAndResetOnNavigation() async throws {
        let provider = try await makeTree()
        let model = PaneViewModel(provider: provider, path: .root, debounce: .milliseconds(20))
        model.start()
        await model.settle()
        try model.userDidSelect([VFSPath("/a")], cursor: VFSPath("/a"))
        model.perform(.expand)
        try await waitUntil { paths(model).count == 5 }

        try await provider.makeFile("/a/a0")
        try provider.watchers.emit(.created(VFSPath("/a/a0")), in: VFSPath("/a"))
        try await model.waitForFlush()
        #expect(paths(model) == ["/a", "/a/sub", "/a/a0", "/a/a1", "/b", "/z"])

        model.sortOrder = FileSortOrder(key: .name, ascending: false)
        await model.settle()
        #expect(paths(model) == ["/b", "/a", "/a/sub", "/a/a1", "/a/a0", "/z"], "children sort with the pane")

        try model.navigate(to: VFSPath("/b"))
        await model.settle()
        #expect(model.expandedPaths.isEmpty)
    }

    @Test func expandingAFolderThatVanishedLeavesItCollapsed() async throws {
        let provider = try await makeTree()
        let model = PaneViewModel(provider: provider, path: .root)
        model.start()
        await model.settle()
        try await provider.base.delete(VFSPath("/b"), recursive: true)
        try model.expand(VFSPath("/b"))
        try await waitUntil { try !model.expandedPaths.contains(VFSPath("/b")) }
        #expect(paths(model) == ["/a", "/b", "/z"])
    }

    @Test func nameCellIndentsByDepthAndShowsDisclosureForFolders() throws {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        coordinator.attach(table)
        let rows = try [
            FileItem(path: VFSPath("/r/a"), kind: .directory),
            FileItem(path: VFSPath("/r/a/f"), kind: .file),
        ]
        var toggled: [VFSPath] = []
        let root = try VFSPath("/r")
        let expanded: Set<VFSPath> = try [VFSPath("/r/a")]
        coordinator.update(from: PaneTableView(
            snapshot: PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selectedPaths: [],
            cursor: nil,
            selectionRequest: 0,
            root: root,
            expandedPaths: expanded,
            sortOrder: FileSortOrder(),
            isActive: false,
            accessibilityLabel: "Pane",
            actions: PaneTableActions(onToggleExpanded: { toggled.append($0) })
        ))
        let folder = try #require(coordinator.tableView(table, viewFor: table.tableColumns[0], row: 0) as? PaneNameCell)
        let file = try #require(coordinator.tableView(table, viewFor: table.tableColumns[0], row: 1) as? PaneNameCell)
        #expect(!folder.disclosure.isHidden && folder.disclosure.state == .on)
        #expect(file.disclosure.isHidden)
        folder.disclosure.performClick(nil)
        #expect(toggled.map(\.string) == ["/r/a"])
    }

    private func waitUntil(_ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while try !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("condition not met in time")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

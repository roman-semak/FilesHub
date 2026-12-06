import Core
import Features
import Foundation
import Testing
import VFS
@testable import UI

@MainActor
struct PaneViewModelTests {
    @Test func loadsAllBatchesSortedWithCursorOnFirstRow() async throws {
        let provider = ScriptedProvider(batchSize: 3)
        for name in ["file10", "file2", "b", "a", ".hidden"] {
            try await provider.makeFile("/\(name)")
        }
        try await provider.makeFolder("/Zdir")
        let model = try PaneViewModel(provider: provider, path: VFSPath("/"))
        model.start()
        await model.settle()

        #expect(model.names == ["Zdir", "a", "b", "file2", "file10"])
        #expect(!model.isLoading)
        #expect(model.cursor?.string == "/Zdir")
        #expect(model.selectionRequest == 1)
    }

    @Test func laterNavigationWinsOverSlowerEarlierOne() async throws {
        let slow = try VFSPath("/slow")
        let provider = ScriptedProvider(listDelays: [slow: .milliseconds(300)])
        try await provider.makeFolder("/slow")
        try await provider.makeFile("/slow/old.txt")
        try await provider.makeFolder("/fast")
        try await provider.makeFile("/fast/new.txt")
        let model = try PaneViewModel(provider: provider, path: VFSPath("/"))

        model.navigate(to: slow)
        let slowLoad = model.loadTask
        try model.navigate(to: VFSPath("/fast"))
        await model.settle()
        await slowLoad?.value
        try await Task.sleep(for: .milliseconds(350)) // let the slow listing finish anyway

        #expect(model.path.string == "/fast")
        #expect(model.names == ["new.txt"])
    }

    @Test func goUpSelectsFolderWeCameFromAndHistoryWorks() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        try await provider.makeFolder("/b")
        try await provider.makeFile("/b/inner.txt")
        let model = try PaneViewModel(provider: provider, path: VFSPath("/b"))
        model.start()
        await model.settle()

        model.goUp()
        await model.settle()
        #expect(model.path == .root)
        #expect(model.cursor?.string == "/b", "cursor returns to the folder we left")

        model.goBack()
        await model.settle()
        #expect(model.path.string == "/b")
        model.goForward()
        await model.settle()
        #expect(model.path == .root)
    }

    @Test func openEntersFoldersAndHandsFilesToCallback() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/dir")
        try await provider.makeFile("/doc.txt")
        let model = PaneViewModel(provider: provider, path: .root)
        var opened: [String] = []
        model.onOpenFile = { opened.append($0.name) }
        model.start()
        await model.settle()

        let file = try #require(model.snapshot.rows.first { $0.name == "doc.txt" })
        model.open(file)
        #expect(opened == ["doc.txt"])

        model.perform(.open) // cursor is on "dir" (first row)
        await model.settle()
        #expect(model.path.string == "/dir")
    }

    @Test func folderSizesForSelectionOrAllAndSurviveRefresh() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        try await provider.makeFile("/a/x", size: 10)
        try await provider.makeFolder("/a/sub")
        try await provider.makeFile("/a/sub/y", size: 5)
        try await provider.makeFolder("/b")
        try await provider.makeFile("/b/z", size: 7)
        try await provider.makeFile("/file", size: 1)
        let model = PaneViewModel(provider: provider, path: .root, debounce: .milliseconds(20))
        model.start()
        await model.settle()
        func size(_ name: String) -> Int64? {
            model.snapshot.rows.first { $0.name == name }?.size
        }

        try model.userDidSelect([VFSPath("/b")], cursor: VFSPath("/b"))
        model.perform(.calculateSizes)
        #expect(model.isCalculatingSizes)
        await model.sizeTask?.value
        #expect(!model.isCalculatingSizes)
        #expect(size("b") == 7)
        #expect(size("a") == nil, "only the selected folder")

        model.userDidSelect([], cursor: nil)
        model.perform(.calculateSizes)
        await model.sizeTask?.value
        #expect(size("a") == 15)
        #expect(size("file") == 1)

        // A watcher refresh re-stats the folder, which reports no size; the computed one stays.
        try provider.watchers.emit(.modified(VFSPath("/a")), in: .root)
        try await model.waitForFlush()
        #expect(size("a") == 15)
        model.sortOrder = FileSortOrder(key: .size, ascending: false, foldersFirst: false)
        await model.settle()
        #expect(model.names == ["a", "b", "file"])
    }

    @Test func navigatingAwayCancelsSizeCalculation() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        let model = PaneViewModel(provider: provider, path: .root)
        model.start()
        await model.settle()
        model.perform(.calculateSizes)
        try model.navigate(to: VFSPath("/a"))
        #expect(!model.isCalculatingSizes)
        await model.sizeTask?.value
        await model.settle()
        #expect(!model.isCalculatingSizes)
    }

    @Test func quickLookCommandBumpsRequest() {
        let model = PaneViewModel(provider: ScriptedProvider(), path: .root)
        model.perform(.quickLook)
        model.perform(.quickLook)
        #expect(model.quickLookRequest == 2)
    }

    @Test func hiddenToggleAndSortChangeRepublish() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/small", size: 1)
        try await provider.makeFile("/big", size: 100)
        try await provider.makeFile("/.secret", size: 50)
        let model = PaneViewModel(provider: provider, path: .root)
        model.start()
        await model.settle()
        #expect(model.names == ["big", "small"])

        model.perform(.toggleHidden)
        await model.settle()
        #expect(model.names == [".secret", "big", "small"])

        let before = model.snapshot.version
        model.sortOrder = FileSortOrder(key: .size, ascending: false)
        await model.settle()
        #expect(model.names == ["big", ".secret", "small"])
        #expect(model.snapshot.version == before + 1)
        #expect(model.snapshot.diff == .reloadAll, "a new order can't be expressed as inserts/removes")
    }

    @Test func missingFolderShowsErrorAndReloadRecovers() async throws {
        let provider = ScriptedProvider()
        let model = try PaneViewModel(provider: provider, path: VFSPath("/later"))
        model.start()
        await model.settle()
        #expect(model.error != nil)
        #expect(model.error?.isPermissionDenied == false)

        try await provider.makeFolder("/later")
        try await provider.makeFile("/later/x")
        model.reload()
        await model.settle()
        #expect(model.error == nil)
        #expect(model.names == ["x"])
    }

    @Test func permissionDeniedIsFlagged() {
        #expect(PaneError(VFSError.permissionDenied(.root)).isPermissionDenied)
    }

    // MARK: Live refresh

    @Test func burstOfEventsProducesOneIncrementalUpdate() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/keep")
        try await provider.makeFile("/gone")
        let model = PaneViewModel(provider: provider, path: .root, debounce: .milliseconds(50))
        model.start()
        await model.settle()
        let before = model.snapshot.version

        // Change the disk first, then emit every event without suspending, so a busy machine can't
        // stretch the burst past the debounce window.
        for index in 0 ..< 30 {
            try await provider.makeFile("/new\(index)")
        }
        try await provider.base.delete(VFSPath("/gone"), recursive: false)
        for index in 0 ..< 30 {
            try provider.watchers.emit(.created(VFSPath("/new\(index)")), in: .root)
        }
        try provider.watchers.emit(.removed(VFSPath("/gone")), in: .root)
        try await model.waitForFlush()

        #expect(model.snapshot.version == before + 1, "debounced into a single publish")
        #expect(model.names.count == 31)
        #expect(!model.names.contains("gone"))
        guard case let .incremental(removed, inserted, _) = model.snapshot.diff else {
            Issue.record("expected an incremental diff, got \(model.snapshot.diff)")
            return
        }
        #expect(removed.count == 1)
        #expect(inserted.count == 30)
    }

    @Test func modifiedFileReloadsOnlyItsRow() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/a", size: 1)
        try await provider.makeFile("/b", size: 1)
        let model = PaneViewModel(provider: provider, path: .root, debounce: .milliseconds(20))
        model.start()
        await model.settle()

        try await provider.makeFile("/b", size: 5)
        try provider.watchers.emit(.modified(VFSPath("/b")), in: .root)
        try await model.waitForFlush()
        #expect(model.snapshot.diff == .incremental(removed: [], inserted: [], reloaded: [1]))
        #expect(model.snapshot.rows[1].size == 5)
    }

    @Test func rescanNeededRelistsTheFolder() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/a")
        let model = PaneViewModel(provider: provider, path: .root, debounce: .milliseconds(20))
        model.start()
        await model.settle()

        try await provider.makeFile("/b") // no per-file event: only a rescan request
        provider.watchers.emit(.rescanNeeded(.root), in: .root)
        try await model.waitForFlush()
        await model.settle()
        #expect(model.names == ["a", "b"])
    }

    @Test func eventsForAFolderWeLeftAreIgnored() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/old")
        try await provider.makeFolder("/new")
        let model = try PaneViewModel(provider: provider, path: VFSPath("/old"), debounce: .milliseconds(20))
        model.start()
        await model.settle()
        try model.navigate(to: VFSPath("/new"))
        await model.settle()

        try await provider.makeFile("/old/late")
        try provider.watchers.emit(.created(VFSPath("/old/late")), in: VFSPath("/old"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.names.isEmpty)
        #expect(model.flushTask == nil)
    }
}

@MainActor
struct DualPaneViewModelTests {
    @Test func switchPaneTogglesActiveSide() {
        let provider = ScriptedProvider()
        let model = DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: .root),
            right: PaneViewModel(provider: provider, path: .root)
        )
        #expect(model.activeSide == .left)
        model.perform(.switchPane, from: .left)
        #expect(model.activeSide == .right)
        #expect(model.activePane === model.right)
        model.activate(.left)
        #expect(model.activeSide == .left)
    }

    @Test func tabsOpenCloseAndCycle() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        let first = PaneViewModel(provider: provider, path: .root)
        first.showsHidden = true
        let model = DualPaneViewModel(left: first, right: PaneViewModel(provider: provider, path: .root))
        model.start()
        await first.settle()
        try first.navigate(to: VFSPath("/a"))

        model.perform(.newTab, from: .left)
        let tabs = model.leftTabs
        #expect(tabs.tabs.count == 2)
        #expect(tabs.selectedIndex == 1)
        #expect(model.left !== first)
        #expect(model.left.path.string == "/a", "a new tab opens on the current folder")
        #expect(model.left.showsHidden, "and keeps the pane's settings")
        await model.left.settle()

        model.perform(.nextTab, from: .left)
        #expect(tabs.selectedIndex == 0, "wraps around")
        model.perform(.previousTab, from: .left)
        #expect(tabs.selectedIndex == 1)

        model.perform(.closeTab, from: .left)
        #expect(tabs.tabs.count == 1)
        #expect(model.left === first)
        model.perform(.closeTab, from: .left)
        #expect(tabs.tabs.count == 1, "the last tab stays")
        #expect(model.rightTabs.tabs.count == 1, "the other side is untouched")
    }

    @Test func closingTabsKeepsSelectionSensible() {
        let provider = ScriptedProvider()
        let tabs = PaneTabs(PaneViewModel(provider: provider, path: .root))
        tabs.newTab()
        tabs.newTab()
        tabs.newTab() // 4 tabs, selected 3
        tabs.select(1)
        tabs.close(at: 0)
        #expect(tabs.selectedIndex == 0, "closing a tab to the left keeps the same tab selected")
        tabs.close(at: 2)
        #expect(tabs.selectedIndex == 0)
        tabs.select(1)
        tabs.close(at: 1)
        #expect(tabs.selectedIndex == 0, "closing the last, selected tab selects its neighbour")
        #expect(tabs.tabs.count == 1)
    }
}

struct PaneKeymapTests {
    @Test func defaultBindings() {
        #expect(Keymap.standard.paneCommand(keyCode: 36, modifiers: []) == .open)
        #expect(Keymap.standard.paneCommand(keyCode: 51, modifiers: []) == .goUp)
        #expect(Keymap.standard.paneCommand(keyCode: 126, modifiers: .command) == .goUp)
        #expect(Keymap.standard.paneCommand(keyCode: 33, modifiers: .command) == .back)
        #expect(Keymap.standard.paneCommand(keyCode: 48, modifiers: .shift) == .switchPane)
        #expect(Keymap.standard.paneCommand(keyCode: 47, modifiers: [.command, .shift]) == .toggleHidden)
        #expect(Keymap.standard.paneCommand(keyCode: 49, modifiers: []) == .quickLook)
        #expect(Keymap.standard.paneCommand(keyCode: 16, modifiers: .command) == .quickLook)
        #expect(Keymap.standard.paneCommand(keyCode: 17, modifiers: .command) == .newTab)
        #expect(Keymap.standard.paneCommand(keyCode: 48, modifiers: .control) == .nextTab)
        #expect(Keymap.standard.paneCommand(keyCode: 48, modifiers: [.control, .shift]) == .previousTab)
        // Irrelevant flags (caps lock, function) are ignored; extra real modifiers are not.
        #expect(Keymap.standard.paneCommand(keyCode: 36, modifiers: [.capsLock]) == .open)
        #expect(Keymap.standard.paneCommand(keyCode: 36, modifiers: [.option]) == nil)
        #expect(Keymap.standard.paneCommand(keyCode: 0, modifiers: []) == nil, "plain letters are left for type-select")
    }
}

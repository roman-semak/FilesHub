import Core
import Features
import Foundation
import Testing
@testable import UI

@MainActor
struct SidebarTests {
    @Test func recentsAreMostRecentFirstWithoutDuplicatesAndBounded() throws {
        let sidebar = SidebarModel()
        for index in 0 ..< 15 {
            try sidebar.noteVisit(VFSPath("/f\(index)"))
        }
        try sidebar.noteVisit(VFSPath("/f10"))
        #expect(sidebar.recents.count == SidebarModel.recentLimit)
        #expect(sidebar.recents.first?.string == "/f10")
        #expect(sidebar.recents.filter { $0.string == "/f10" }.count == 1)
        #expect(sidebar.recents.last?.string == "/f5", "f0…f4 fell off; f10 moved up, so f5 is last")
    }

    @Test func panesAndTheirTabsFeedRecentsAndOpenUsesActivePane() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        try await provider.makeFolder("/b")
        let model = DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: .root),
            right: PaneViewModel(provider: provider, path: .root)
        )
        model.start()
        // Let the initial loads of "/" finish first, so they can't land in Recent later.
        await model.left.settle()
        await model.right.settle()
        model.activate(.right)
        try model.open(VFSPath("/a"))
        #expect(model.right.path.string == "/a")
        #expect(model.left.path.isRoot)

        await model.right.settle()

        model.perform(.newTab, from: .right)
        try model.right.navigate(to: VFSPath("/b"))
        await model.right.settle()
        try model.left.navigate(to: VFSPath("/missing"))
        await model.left.settle()
        #expect(
            model.sidebar.recents.map(\.string).prefix(2) == ["/b", "/a"],
            "failed folders aren't recent: \(model.sidebar.recents)"
        )
    }
}

@MainActor
struct SidebarShortcutsTests {
    private func row(_ command: KeymapCommand, in rows: [SidebarShortcuts.Row]) -> SidebarShortcuts.Row? {
        rows.first { $0.command == command }
    }

    @Test func rowsCarryTheKeysOfTheActiveKeymap() {
        let rows = SidebarShortcuts.rows(for: KeymapPreset.totalCommander.keymap)
        #expect(row(.pane(.copyToOtherPane), in: rows)?.keys == "F5")
        // The menu's shortcut wins over F7, like in the palette.
        #expect(row(.pane(.newFolder), in: rows)?.keys == KeyShortcut(parsing: "shift+cmd+n")?.displayString)
        #expect(rows.map(\.command) == rows.map(\.command).filter(SidebarShortcuts.commands.contains))
    }

    @Test func aCommandWithoutAKeyIsLeftOut() {
        let keymap = KeymapPreset.totalCommander.keymap.setting([], for: KeymapCommand.pane(.newFolder).id)
        let rows = SidebarShortcuts.rows(for: keymap)
        #expect(row(.pane(.newFolder), in: rows) == nil)
        #expect(row(.pane(.copyToOtherPane), in: rows) != nil)
    }

    @Test func aCustomKeyShowsUpAtOnce() throws {
        let shortcut = try #require(KeyShortcut(parsing: "opt+cmd+k"))
        let keymap = KeymapPreset.totalCommander.keymap.setting([shortcut], for: KeymapCommand.pane(.newFolder).id)
        let rows = SidebarShortcuts.rows(for: keymap)
        #expect(row(.pane(.newFolder), in: rows)?.keys == shortcut.displayString)
    }
}

@MainActor
struct FavoritesPinTests {
    private func path(_ text: String) throws -> VFSPath {
        try VFSPath(text)
    }

    private func sidebar() throws -> SidebarModel {
        try SidebarModel(favorites: [SidebarItem(path: path("/Users/me"), title: "Home", systemImage: "house")])
    }

    @Test func pinAddsAFolderOnceAndSkipsStandardFavorites() throws {
        let sidebar = try sidebar()
        try sidebar.pin([path("/Projects"), path("/Projects"), path("/Users/me")])
        #expect(sidebar.pinned.map(\.title) == ["Projects"])
        #expect(sidebar.allFavorites.map(\.title) == ["Home", "Projects"])
        #expect(try sidebar.isFavorite(path("/Users/me")) && !sidebar.isPinned(path("/Users/me")))
    }

    @Test func onlyPinnedFoldersCanBeRemoved() throws {
        let sidebar = try sidebar()
        try sidebar.pin([path("/Projects")])
        try sidebar.unpin(path("/Users/me"))
        #expect(sidebar.allFavorites.count == 2, "Home stays")
        try sidebar.unpin(path("/Projects"))
        #expect(sidebar.pinned.isEmpty)
    }

    @Test func changesAreHandedToTheApp() throws {
        let sidebar = try sidebar()
        var saved: [[String]] = []
        sidebar.onPinnedChange = { saved.append($0.map(\.string)) }
        try sidebar.pin([path("/a"), path("/b")])
        try sidebar.pin([path("/a")])
        try sidebar.unpin(path("/a"))
        #expect(saved == [["/a", "/b"], ["/b"]], "a pin that changes nothing is not reported")
        try sidebar.pin([path("/c")], notify: false)
        #expect(saved.count == 2, "restoring the saved list is not a change")
    }

    @Test func pinnedFoldersSurviveASaveAndMissingOnesAreDropped() throws {
        let suite = try #require(UserDefaults(suiteName: "PinnedFoldersTests.\(UUID().uuidString)"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = try VFSPath(folder.path)
        let gone = try VFSPath("/definitely/not/here-\(UUID().uuidString)")
        PinnedFolders.save([kept, gone], to: suite)
        #expect(PinnedFolders.load(from: suite) == [kept])
    }

    @Test func droppedFilesAreIgnoredAndFoldersKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("dir")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try PinnedFolders.folders(in: [file, folder]) == [VFSPath(folder.path)])
        #expect(try PinnedFolders.folders(in: [#require(URL(string: "https://example.com/dir/"))]).isEmpty)
    }
}

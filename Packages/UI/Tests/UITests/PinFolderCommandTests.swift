import AppKit
import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// "Add to Favorites": the pin commands on the window, with a provider standing in for the local disk.
@MainActor
struct PinFolderCommandTests {
    private let memory = InMemoryProvider()

    private func makeWindow(isLocal: Bool = true) async throws -> DualPaneViewModel {
        for folder in ["/left", "/left/docs", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right")),
            sidebar: SidebarModel()
        )
        if isLocal {
            window.fileURLProvider = memory
        }
        window.pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 2 && !window.right.isLoading }
        return window
    }

    private func select(_ name: String, in window: DualPaneViewModel) throws {
        let path = try VFSPath("/left/\(name)")
        window.left.userDidSelect([path], cursor: path)
    }

    @Test func aSelectedFolderIsPinnedAndPinnedAgainRemovesIt() async throws {
        let window = try await makeWindow()
        try select("docs", in: window)
        #expect(MenuItems.title(of: .pane(.pinFolder), model: window) == PaneCommand.pinFolder.info.title)
        window.perform(.pinFolder, from: .left)
        #expect(window.sidebar.pinned.map(\.path.string) == ["/left/docs"])
        #expect(MenuItems.title(of: .pane(.pinFolder), model: window).contains("Remove"))
        window.perform(.pinFolder, from: .left)
        #expect(window.sidebar.pinned.isEmpty)
    }

    @Test func aFileCannotBePinned() async throws {
        let window = try await makeWindow()
        try select("a.txt", in: window)
        #expect(!window.canPerform(.pinFolder, from: .left))
        #expect(!window.isAvailable(.pinFolder))
        window.perform(.pinFolder, from: .left)
        #expect(window.sidebar.pinned.isEmpty)
    }

    @Test func theShownFolderCanBePinnedWhateverIsSelected() async throws {
        let window = try await makeWindow()
        try select("a.txt", in: window)
        #expect(window.canPerform(.pinCurrentFolder, from: .left))
        window.perform(.pinCurrentFolder, from: .left)
        #expect(window.sidebar.pinned.map(\.path.string) == ["/left"])
        #expect(MenuItems.title(of: .pane(.pinCurrentFolder), model: window).contains("Remove"))
    }

    @Test func aStandardFavoriteHasNothingToPin() async throws {
        let window = try await makeWindow()
        window.sidebar.favorites = try [SidebarItem(path: VFSPath("/left/docs"), title: "Docs", systemImage: "doc")]
        try select("docs", in: window)
        #expect(!window.canPerform(.pinFolder, from: .left), "already there, and standard places can't be removed")
    }

    @Test func nothingIsPinnedOutsideTheLocalDisk() async throws {
        let window = try await makeWindow(isLocal: false)
        try select("docs", in: window)
        #expect(!window.canPerform(.pinFolder, from: .left))
        #expect(!window.canPerform(.pinCurrentFolder, from: .left))
    }

    @Test func theContextMenusOfferPinning() {
        #expect(MenuLayout.itemContextMenu.contains(.pane(.pinFolder)))
        #expect(MenuLayout.emptyContextMenu.contains(.pane(.pinCurrentFolder)))
        #expect(PaneCommand.pinFolder.isWindowCommand && PaneCommand.pinCurrentFolder.isWindowCommand)
    }
}

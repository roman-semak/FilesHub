import AppKit
import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

@MainActor
struct FileToolbarButtonsTests {
    private func makeWindow(readOnly: Bool = false) async throws -> DualPaneViewModel {
        let memory = InMemoryProvider()
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        let provider: any FileSystemProvider = readOnly
            ? FaultyProvider(base: memory, hiding: [.move, .makeDirectory, .write, .delete])
            : memory
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: VFSPath("/left")),
            right: PaneViewModel(provider: provider, path: VFSPath("/right"))
        )
        window.pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 1 && !window.right.isLoading }
        let file = try VFSPath("/left/a.txt")
        window.left.userDidSelect([file], cursor: file)
        return window
    }

    @Test func everyToolbarCommandHasAMenuPlaceAndAName() {
        let placed = Set(MenuLayout.all.flatMap(\.self).compactMap { entry -> PaneCommand? in
            if case let .command(.pane(command)) = entry {
                command
            } else {
                nil
            }
        })
        for item in ToolbarCommands.files {
            #expect(placed.contains(item.command), "\(item.command)")
            #expect(!item.command.info.title.isEmpty)
        }
        #expect(ToolbarCommands.files.map(\.command) == [.newFolder, .newFile, .copyToOtherPane, .moveToOtherPane])
    }

    @Test func navigationButtonsAreBackForwardAndUpWithTheirKeys() async throws {
        #expect(ToolbarCommands.navigation.map(\.command) == [.back, .forward, .goUp])
        let window = try await makeWindow()
        #expect(ToolbarCommands.help(for: .back, model: window) == "Back (⌘[)")
        #expect(ToolbarCommands.help(for: .goUp, model: window).hasPrefix("Enclosing Folder ("))
    }

    @Test func theTooltipHasTheNameAndTheKey() async throws {
        let window = try await makeWindow()
        let help = ToolbarCommands.help(for: .copyToOtherPane, model: window)
        #expect(help == "Copy to Other Pane (F5)")
        window.keymap = window.keymap.setting([], for: KeymapCommand.pane(.copyToOtherPane).id)
        #expect(ToolbarCommands.help(for: .copyToOtherPane, model: window) == "Copy to Other Pane")
    }

    @Test func theButtonsFollowWhatThePaneCanDo() async throws {
        let writable = try await makeWindow()
        #expect(ToolbarCommands.files.allSatisfy { writable.isAvailable($0.command) })
        let readOnly = try await makeWindow(readOnly: true)
        #expect(ToolbarCommands.files.allSatisfy { !readOnly.isAvailable($0.command) }, "nothing can be written there")
    }

    @Test func aButtonRunsItsCommandOnTheActivePane() async throws {
        let window = try await makeWindow()
        window.perform(.newFolder, from: window.activeSide)
        guard case .name? = window.prompt else {
            Issue.record("New Folder opened no name prompt")
            return
        }
    }
}

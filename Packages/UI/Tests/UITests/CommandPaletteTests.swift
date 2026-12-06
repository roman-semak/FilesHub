import AppKit
import Core
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// The command registry, enabled states, recents and running commands from the palette.
@MainActor
struct CommandPaletteTests {
    private let memory = InMemoryProvider()
    private let defaults: UserDefaults

    init() throws {
        let suite = "CommandPaletteTests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeWindow(files: [String] = ["/left/a.txt"]) async throws -> DualPaneViewModel {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for file in files {
            try await memory.writeAll(VFSPath(file), data: Data("x".utf8))
        }
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        window.commandRecents = CommandRecents(defaults: defaults)
        window.start()
        try await waitFor { !window.left.isLoading && !window.right.isLoading }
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

    @Test func registryListsEveryPaneAndWindowCommand() async throws {
        let window = try await makeWindow()
        let ids = Set(CommandRegistry.descriptors(for: window).map(\.id))
        for command in PaneCommand.allCases {
            #expect(ids.contains(CommandRegistry.id(command)), "missing \(command)")
            #expect(!command.info.title.isEmpty)
            #expect(!command.info.symbol.isEmpty)
        }
        for command in WindowCommand.allCases {
            #expect(ids.contains(CommandRegistry.id(command)), "missing \(command)")
        }
        #expect(ids.count == CommandRegistry.descriptors(for: window).count, "ids are unique")
    }

    @Test func shownShortcutsAreTheBoundOnes() async throws {
        let window = try await makeWindow()
        for descriptor in CommandRegistry.descriptors(for: window) {
            guard let shortcut = descriptor.shortcut, let command = KeymapCommand(id: descriptor.id) else { continue }
            #expect(
                window.keymap.command(keyCode: shortcut.keyCode, modifiers: shortcut.eventModifiers) == command,
                "\(command) shows \(shortcut.displayString)"
            )
        }
        let shown = Dictionary(uniqueKeysWithValues: CommandRegistry.descriptors(for: window).map { ($0.id, $0) })
        #expect(shown["pane.newFolder"]?.shortcut?.displayString == "⇧⌘N")
        #expect(shown["pane.copyToOtherPane"]?.shortcut?.displayString == "F5")
        #expect(shown["pane.deletePermanently"]?.shortcut?.displayString == "⌥⌘⌫")
    }

    @Test func enabledStateFollowsCursorAndCapabilities() async throws {
        let window = try await makeWindow()
        #expect(!window.isAvailable(.closeTab))
        #expect(!window.isAvailable(.back))
        #expect(window.isAvailable(.newFolder))
        #expect(window.isAvailable(.goUp))
        try window.left.userDidSelect([], cursor: VFSPath("/left/a.txt"))
        #expect(window.isAvailable(.trash))
        #expect(window.isAvailable(.edit))

        let readOnly = FaultyProvider(base: memory, hiding: [.move, .makeDirectory, .write, .delete])
        let locked = try DualPaneViewModel(
            left: PaneViewModel(provider: readOnly, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        #expect(!locked.isAvailable(.newFolder))
        #expect(!locked.isAvailable(.rename))
        let descriptor = CommandRegistry.descriptors(for: locked).first { $0.id == "pane.newFolder" }
        #expect(descriptor?.isEnabled == false)
    }

    @Test func dialogsDisableFileCommands() async throws {
        let window = try await makeWindow()
        window.showCommandPalette()
        #expect(window.palette != nil)
        #expect(!window.isAvailable(.newFolder))
        #expect(!window.canShowPalette)
    }

    @Test func recentsAreNewestFirstCappedAndPersisted() {
        let recents = CommandRecents(defaults: defaults, limit: 3)
        for id in ["a", "b", "c", "b", "d"] {
            recents.record(id)
        }
        #expect(recents.ids == ["d", "b", "c"])
        #expect(CommandRecents(defaults: defaults, limit: 3).ids == ["d", "b", "c"])
        #expect(recents.rank(of: "b") == 1)
        #expect(recents.rank(of: "a") == nil)
    }

    @Test func recentCommandsComeFirstAndDisabledLast() {
        let recents = CommandRecents(defaults: defaults)
        recents.record("reload")
        let commands = [
            CommandDescriptor(id: "copy", title: "Copy", symbol: "doc") {},
            CommandDescriptor(id: "off", title: "Off", symbol: "doc", isEnabled: false) {},
            CommandDescriptor(id: "reload", title: "Reload", symbol: "doc") {},
        ]
        let model = CommandPaletteModel(commands: commands, recents: recents)
        #expect(model.rows.map(\.id) == ["reload", "copy", "off"])
        model.query = "o"
        #expect(model.rows.last?.id == "off")
        model.query = "rl"
        #expect(model.rows.map(\.id) == ["reload"])
        #expect(model.rows.first?.highlights == [0 ..< 1, 2 ..< 3])
        model.query = "zzz"
        #expect(model.rows.isEmpty)
        #expect(model.selection == nil)
    }

    @Test func disabledCommandsDoNotRun() {
        let model = CommandPaletteModel(
            commands: [CommandDescriptor(id: "off", title: "Off", symbol: "doc", isEnabled: false) {}],
            recents: CommandRecents(defaults: defaults)
        )
        #expect(model.takeSelectedCommand() == nil)
        #expect(CommandRecents(defaults: defaults).ids.isEmpty)
    }

    @Test func selectionMovesAndStopsAtTheEnds() {
        let commands = ["a", "b", "c"].map { CommandDescriptor(id: $0, title: $0, symbol: "doc") {} }
        let model = CommandPaletteModel(commands: commands, recents: CommandRecents(defaults: defaults))
        #expect(model.selection == 0)
        model.moveSelection(by: -1)
        #expect(model.selection == 0)
        model.moveSelection(by: 8)
        #expect(model.selection == 2)
    }

    @Test func runningACommandActsOnTheActivePaneAfterDismissal() async throws {
        let window = try await makeWindow()
        window.showCommandPalette()
        guard case let .commands(model) = window.palette else {
            Issue.record("no palette")
            return
        }
        model.query = "new tab"
        #expect(model.selectedRow?.id == "pane.newTab")
        window.runSelectedCommand(model)
        #expect(window.palette == nil)
        #expect(window.leftTabs.tabs.count == 1, "runs only once the sheet is gone")
        window.paletteDidDismiss()
        #expect(window.leftTabs.tabs.count == 2)
        #expect(window.commandRecents.ids.first == "pane.newTab")
    }
}

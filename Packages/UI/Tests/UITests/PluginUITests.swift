import AppKit
import Core
import Features
import Foundation
import Plugins
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Plugin commands in the palette, the keymap, Settings ▸ Keyboard and the window.
@MainActor
struct PluginUITests {
    private let memory = InMemoryProvider()
    private let root: URL
    private let defaults: UserDefaults

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "PluginUITests-\(UUID().uuidString)")
        defaults = try #require(UserDefaults(suiteName: "PluginUITests-\(UUID().uuidString)"))
    }

    /// A manager over a temp Plugins folder holding one plugin, `tools`, with the given script.
    private func makeManager(
        script: String,
        shortcut: String = "ctrl+opt+u",
        enable: Bool = true
    ) async throws -> PluginManager {
        let folder = root.appending(path: "Plugins/tools")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
        {"id": "tools", "name": "Tools", "version": "1.0", "apiVersion": 1, "permissions": ["operations"],
         "commands": [{"id": "copyOver", "title": "Copy Over", "shortcut": "\(shortcut)"}]}
        """
        try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        try Data(script.utf8).write(to: folder.appending(path: "main.js"))
        let manager = PluginManager(
            directory: PluginDirectory(url: root.appending(path: "Plugins")),
            enablement: PluginEnablement(defaults: defaults), timeLimit: .milliseconds(300)
        )
        await manager.reload()
        if enable {
            await manager.setEnabled(true, for: "tools")
        }
        return manager
    }

    private func makeWindow(plugins: PluginManager) async throws -> DualPaneViewModel {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        window.commandRecents = CommandRecents(defaults: defaults)
        window.plugins = plugins
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 1 && !window.right.isLoading }
        return window
    }

    private func makeStore() -> KeymapStore {
        KeymapStore(file: KeymapFile(directory: root), defaults: defaults)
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

    private let copyScript = """
    dualpane.registerCommand("copyOver", function (ctx) {
      dualpane.copy(ctx.selection);
      dualpane.showMessage("Copied " + ctx.selection.length);
    });
    """

    @Test func enabledPluginCommandsAppearInThePalette() async throws {
        let manager = try await makeManager(script: copyScript)
        let window = try await makeWindow(plugins: manager)
        let descriptor = try #require(CommandRegistry.descriptors(for: window)
            .first { $0.id == "plugin.tools.copyOver" })
        #expect(descriptor.title == "Copy Over")
        #expect(descriptor.subtitle == "Tools")
        #expect(descriptor.isEnabled)

        await manager.setEnabled(false, for: "tools")
        #expect(!CommandRegistry.descriptors(for: window).contains { $0.id.hasPrefix("plugin.") })
    }

    @Test func disabledPluginsOfferNoCommands() async throws {
        let manager = try await makeManager(script: copyScript, enable: false)
        let window = try await makeWindow(plugins: manager)
        #expect(!CommandRegistry.descriptors(for: window).contains { $0.id.hasPrefix("plugin.") })
        #expect(window.runPluginCommand(PluginCommandID(pluginID: "tools", commandID: "copyOver"), from: .left) == nil)
    }

    @Test func runningACommandCopiesThroughTheEngine() async throws {
        let manager = try await makeManager(script: copyScript)
        let window = try await makeWindow(plugins: manager)
        try window.left.userDidSelect([VFSPath("/left/a.txt")], cursor: VFSPath("/left/a.txt"))
        let task = try #require(window.runPluginCommand(
            PluginCommandID(pluginID: "tools", commandID: "copyOver"),
            from: .left
        ))
        await task.value
        #expect(try await memory.listAll(VFSPath("/right")).map(\.name) == ["a.txt"])
        #expect(window.pluginNotice?.message == "Copied 1")
        // It went through the operations center, so it can be undone like an F5.
        #expect(window.operations.items.count == 1)
        #expect(window.history.undoTitle != nil)
    }

    @Test func failuresAreShownNotThrown() async throws {
        let manager = try await makeManager(script: """
        dualpane.registerCommand("copyOver", function () { dualpane.mkdir("x"); while (true) {} });
        """)
        let window = try await makeWindow(plugins: manager)
        let task = try #require(window.runPluginCommand(
            PluginCommandID(pluginID: "tools", commandID: "copyOver"),
            from: .left
        ))
        await task.value
        #expect(window.pluginNotice?.message == PluginError.timedOut(seconds: 0.3).localizedDescription)
        #expect(window.operations.items.isEmpty, "nothing is submitted when the call fails")
        #expect(manager.errors["tools"] != nil)
    }

    @Test func pluginCommandsCanBeBoundInTheKeymap() async throws {
        let manager = try await makeManager(script: copyScript)
        let store = makeStore()
        store.follow(manager)
        let command = KeymapCommand.plugin(PluginCommandID(pluginID: "tools", commandID: "copyOver"))
        #expect(KeymapCommand(id: "plugin.tools.copyOver") == command)
        #expect(store.allCommands.last == command)
        #expect(store.title(of: command) == "Copy Over")
        // ⌃⌥U from the manifest: key code 32 is U.
        #expect(store.keymap.command(keyCode: 32, modifiers: [.control, .option]) == command)

        let functionKey = try #require(KeyShortcut(parsing: "f9"))
        #expect(store.assign(functionKey, to: command) == .assigned(takenFrom: []))
        let again = KeymapStore(file: KeymapFile(directory: root), defaults: defaults)
        again.follow(manager)
        #expect(again.keymap.command(keyCode: 101, modifiers: []) == command, "saved in keymap.json")

        let settings = KeyboardSettingsModel(store: store)
        let section = try #require(settings.sections.first { $0.category == .plugins })
        #expect(section.rows.map(\.title) == ["Copy Over"])

        // Turning the plugin off removes the command but keeps its binding (`again` follows now).
        await manager.setEnabled(false, for: "tools")
        #expect(!again.allCommands.contains(command))
        #expect(again.keymap.command(keyCode: 101, modifiers: []) == nil)
        again.reset(.pane(.reload)) // saves keymap.json again
        #expect(again.overrides.bindings[command.id]?.first == functionKey, "kept in keymap.json for later")
    }

    @Test func reservedManifestShortcutsAreDropped() async throws {
        let manager = try await makeManager(script: copyScript, shortcut: "cmd+q")
        let store = makeStore()
        store.follow(manager)
        let command = KeymapCommand.plugin(PluginCommandID(pluginID: "tools", commandID: "copyOver"))
        #expect(store.allCommands.contains(command))
        #expect(store.keymap.shortcuts(for: command.id).isEmpty)
    }
}

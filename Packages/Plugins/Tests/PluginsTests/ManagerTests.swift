import Foundation
import Testing
@testable import Plugins

@MainActor
struct ManagerTests {
    private let defaults: UserDefaults
    private let folder: TempPluginFolder

    init() throws {
        let suite = "PluginManagerTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        folder = try TempPluginFolder()
    }

    private func makeManager() -> PluginManager {
        PluginManager(
            directory: folder.directory, enablement: PluginEnablement(defaults: defaults), timeLimit: .milliseconds(300)
        )
    }

    @Test func pluginsAreDisabledByDefault() async throws {
        // The script would fail if it ran: a disabled plugin's script is never evaluated.
        try folder.add(
            folder: "sample", manifest: TestPlugins.manifestJSON(),
            script: "throw new Error('must not run'); dualpane.registerCommand('run', function () {});"
        )
        let manager = makeManager()
        await manager.reload()

        #expect(manager.plugins.map(\.id) == ["sample"])
        #expect(!manager.isEnabled("sample"))
        #expect(manager.commands.isEmpty)
        #expect(manager.errors.isEmpty)
        let id = PluginCommandID(pluginID: "sample", commandID: "run")
        await #expect(throws: PluginError.notEnabled("sample")) {
            try await manager.run(id, context: TestPlugins.context)
        }
    }

    @Test func enablingLoadsCommandsAndIsRemembered() async throws {
        try folder.add(
            folder: "sample", manifest: TestPlugins.manifestJSON(commands: ["run", "two"]),
            script: """
            dualpane.registerCommand('run', function (ctx) { dualpane.showMessage(ctx.activePane.path); });
            dualpane.registerCommand('two', function () {});
            """
        )
        let manager = makeManager()
        var announced: [[PluginManager.Command]] = []
        manager.onCommandsChanged = { announced.append($0) }
        await manager.reload()
        await manager.setEnabled(true, for: "sample")

        #expect(manager.commands.map(\.id.fullID) == ["plugin.sample.run", "plugin.sample.two"])
        #expect(manager.commands.first?.title == "Run run")
        #expect(manager.commands.first?.pluginName == "Sample sample")
        #expect(announced.count == 1)
        let result = try await manager.run(
            PluginCommandID(pluginID: "sample", commandID: "run"),
            context: TestPlugins.context
        )
        #expect(result.messages == ["/left"])

        // A second manager on the same defaults starts with it enabled.
        let again = makeManager()
        await again.reload()
        #expect(again.commands.count == 2)

        await manager.setEnabled(false, for: "sample")
        #expect(manager.commands.isEmpty)
        #expect(announced.last?.isEmpty == true)
        #expect(PluginEnablement(defaults: defaults).enabledIDs.isEmpty)
    }

    @Test func loadAndRunErrorsAreShownPerPlugin() async throws {
        try folder.add(folder: "broken", manifest: TestPlugins.manifestJSON(id: "broken"), script: "while (true) {}")
        try folder.add(
            folder: "flaky", manifest: TestPlugins.manifestJSON(id: "flaky"),
            script: "dualpane.registerCommand('run', function () { null.x; });"
        )
        try folder.add(folder: "invalid", manifest: "{}", script: "")
        let manager = makeManager()
        await manager.reload()
        await manager.setEnabled(true, for: "broken")
        await manager.setEnabled(true, for: "flaky")

        #expect(manager.issues.map(\.folder) == ["invalid"])
        #expect(manager.errors["broken"] == PluginError.timedOut(seconds: 0.3).localizedDescription)
        #expect(manager.commands.map(\.id.fullID) == ["plugin.flaky.run"])
        await #expect(throws: PluginError.self) {
            try await manager.run(PluginCommandID(pluginID: "flaky", commandID: "run"), context: TestPlugins.context)
        }
        #expect(manager.errors["flaky"]?.contains("TypeError") == true)
    }

    @Test func reloadPicksUpChangedScripts() async throws {
        try folder.add(
            folder: "sample", manifest: TestPlugins.manifestJSON(),
            script: "dualpane.registerCommand('run', function () { dualpane.showMessage('v1'); });"
        )
        let manager = makeManager()
        await manager.reload()
        await manager.setEnabled(true, for: "sample")
        let id = PluginCommandID(pluginID: "sample", commandID: "run")
        #expect(try await manager.run(id, context: TestPlugins.context).messages == ["v1"])

        try folder.add(
            folder: "sample", manifest: TestPlugins.manifestJSON(),
            script: "dualpane.registerCommand('run', function () { dualpane.showMessage('v2'); });"
        )
        await manager.reload()
        #expect(try await manager.run(id, context: TestPlugins.context).messages == ["v2"])
    }
}

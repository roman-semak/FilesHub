import Foundation
import Testing
@testable import Plugins

/// The sample plugin in `docs/plugins/example` stays valid (read in place, never written).
struct ExamplePluginTests {
    private var exampleFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // PluginsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Plugins
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo
            .appending(path: "docs/plugins/example")
    }

    @Test func loadsAndRuns() async throws {
        let plugin = try PluginDirectory.load(exampleFolder)
        #expect(plugin.manifest.commands.map(\.id) == ["showSelection", "datedFolder", "copyOver"])
        let runtime = try PluginRuntime(plugin: plugin)
        try await runtime.load()

        let shown = try await runtime.run("showSelection", context: TestPlugins.context)
        #expect(shown.messages == ["2 selected:\na.txt\nb.txt"])
        let dated = try await runtime.run("datedFolder", context: TestPlugins.context)
        guard case let .makeDirectory(name) = dated.actions.first else {
            Issue.record("expected a folder")
            return
        }
        #expect(name.count == 10)
        let copied = try await runtime.run("copyOver", context: TestPlugins.context)
        #expect(copied.actions == [.copy(items: ["/left/a.txt", "/left/b.txt"], folder: nil)])
        let empty = PluginContext(activePath: "/left", otherPath: "/right", selection: [])
        await #expect {
            try await runtime.run("copyOver", context: empty)
        } throws: { error in
            guard case let .javaScript(message, line) = error as? PluginError else { return false }
            return message == "Error: Select something first." && line != nil
        }
    }
}

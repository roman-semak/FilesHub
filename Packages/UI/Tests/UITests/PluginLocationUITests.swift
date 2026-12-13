import Core
import Foundation
import Plugins
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// A provider plugin's file system as a location: palette entry, opening it in a pane (ADR 0019).
@MainActor
struct PluginLocationUITests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "PluginLocationUITests-\(UUID().uuidString)")

    /// `memo`: a read-only file system with two files, implemented in the script (no network).
    private func makeManager(script: String) async throws -> PluginManager {
        let folder = root.appending(path: "Plugins/memo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
        {"id": "memo", "name": "Memo", "version": "1", "apiVersion": 1,
         "providers": [{"id": "notes", "title": "Notes"}]}
        """
        try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        try Data(script.utf8).write(to: folder.appending(path: "main.js"))
        let defaults = try #require(UserDefaults(suiteName: "PluginLocationUITests-\(UUID().uuidString)"))
        let manager = PluginManager(
            directory: PluginDirectory(url: root.appending(path: "Plugins")),
            enablement: PluginEnablement(defaults: defaults)
        )
        await manager.reload()
        await manager.setEnabled(true, for: "memo")
        return manager
    }

    private static let notes = """
    dualpane.registerProvider("notes", {
      list: function () {
        return [{ name: "a.txt", kind: "file", size: 1 }, { name: "b.txt", kind: "file", size: 2 }];
      },
      stat: function (path) { return path === "/" ? { kind: "directory" } : { kind: "file", size: 1 }; },
      read: function () { return new Uint8Array(0); }
    });
    """

    private func makeWindow(_ plugins: PluginManager) throws -> DualPaneViewModel {
        let memory = InMemoryProvider()
        let window = DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: .root), right: PaneViewModel(provider: memory, path: .root)
        )
        window.plugins = plugins
        return window
    }

    @Test func aLocationOpensInTheActivePane() async throws {
        let plugins = try await makeManager(script: Self.notes)
        let window = try makeWindow(plugins)
        let location = try #require(plugins.locations.first)

        await window.showPluginLocation(location)
        #expect(window.activePane.provider.id == location.providerIdentifier)
        #expect(window.activePluginLocation == location)
        #expect(window.activePane.locationName == "Notes")
        #expect(!window.activePane.provider.capabilities.contains(.trash), "no Trash: deleting asks first")
        #expect(window.connectionError == nil)
    }

    @Test func theLocationIsInThePalette() async throws {
        let plugins = try await makeManager(script: Self.notes)
        let window = try makeWindow(plugins)
        let commands = CommandRegistry.descriptors(for: window)
        let entry = try #require(commands.first { $0.id == "pluginLocation.memo/notes" })
        #expect(entry.title == "Open Notes")
        #expect(entry.subtitle == "Memo")
    }

    @Test func aFailingLocationReportsInsteadOfOpening() async throws {
        let failing = Self.notes.replacingOccurrences(
            of: #"return path === "/" ? { kind: "directory" } : { kind: "file", size: 1 };"#,
            with: #"throw dualpane.error("permissionDenied", "no");"#
        )
        let plugins = try await makeManager(script: failing)
        let window = try makeWindow(plugins)
        let before = window.activePane.provider.id
        try await window.showPluginLocation(#require(plugins.locations.first))
        #expect(window.activePane.provider.id == before)
        #expect(window.connectionError?.serverName == "Notes")
    }
}

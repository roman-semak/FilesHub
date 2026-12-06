import Foundation
import Testing
@testable import Plugins

struct ManifestTests {
    private func decode(_ json: String) throws(PluginManifestError) -> PluginManifest {
        try PluginManifest.decode(Data(json.utf8))
    }

    @Test func parsesAValidManifest() throws {
        let manifest = try decode("""
        {"id": "tools", "name": " Tools ", "version": "1.2.0", "apiVersion": 1, "description": "Handy",
         "commands": [{"id": "copyNames", "title": "Copy Names", "shortcut": "ctrl+opt+c"},
                      {"id": "clean", "title": "Clean", "shortcut": ""}],
         "permissions": ["operations"], "unknownKey": true}
        """)
        #expect(manifest.id == "tools")
        #expect(manifest.name == "Tools")
        #expect(manifest.version == "1.2.0")
        #expect(manifest.summary == "Handy")
        #expect(manifest.commands.map(\.id) == ["copyNames", "clean"])
        #expect(manifest.commands[0].shortcut == "ctrl+opt+c")
        #expect(manifest.commands[1].shortcut == nil)
        #expect(manifest.allows(.operations))
    }

    @Test func permissionsAreOptional() throws {
        let manifest = try decode("""
        {"id": "a", "name": "A", "version": "1", "apiVersion": 1, "commands": [{"id": "x", "title": "X"}]}
        """)
        #expect(manifest.permissions.isEmpty)
        #expect(!manifest.allows(.operations))
    }

    /// A manifest with one key replaced (`nil` removes it).
    private static func json(_ overrides: [String: Any?]) -> String {
        var object: [String: Any] = [
            "id": "a", "name": "A", "version": "1", "apiVersion": 1, "commands": [["id": "x", "title": "X"]],
        ]
        for (key, value) in overrides {
            object[key] = value
        }
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    @Test(arguments: [
        (json(["id": nil]), PluginManifestError.missingKey("id")),
        (json(["id": "A b"]), .invalidPluginID("A b")),
        (json(["id": "a.b"]), .invalidPluginID("a.b")),
        (json(["id": "-a"]), .invalidPluginID("-a")),
        (json(["name": nil]), .missingKey("name")),
        (json(["version": "  "]), .missingKey("version")),
        (json(["apiVersion": nil]), .missingKey("apiVersion")),
        (json(["apiVersion": 2]), .unsupportedAPIVersion(2)),
        (json(["commands": []]), .noCommands),
        (json(["commands": [["id": "x.y", "title": "X"]]]), .invalidCommandID("x.y")),
        (json(["commands": [["id": "x"]]]), .missingKey("commands.x.title")),
        (json(["commands": [["id": "x", "title": "X"], ["id": "x", "title": "Y"]]]), .duplicateCommandID("x")),
        (json(["permissions": ["network"]]), .unknownPermission("network")),
    ])
    func rejectsInvalidManifests(json: String, expected: PluginManifestError) {
        #expect(throws: expected) {
            try decode(json)
        }
        #expect(expected.errorDescription?.isEmpty == false)
    }

    @Test func malformedJSONIsUnreadable() {
        for text in ["{", "[]", #"{"id": 5}"#] {
            #expect {
                try decode(text)
            } throws: { error in
                guard case .unreadable = error as? PluginManifestError else { return false }
                return true
            }
        }
    }

    @Test func commandIDsRoundTrip() {
        let id = PluginCommandID(pluginID: "tools", commandID: "copyNames")
        #expect(id.fullID == "plugin.tools.copyNames")
        #expect(PluginCommandID("plugin.tools.copyNames") == id)
        #expect(PluginCommandID("pane.newFolder") == nil)
        #expect(PluginCommandID("plugin.tools") == nil)
        #expect(PluginCommandID("plugin.a.b.c") == nil)
        #expect(PluginCommandID("plugin..x") == nil)
    }
}

struct PluginDirectoryTests {
    @Test func loadsValidPluginsAndReportsInvalidOnes() async throws {
        let folder = try TempPluginFolder()
        try folder.add(folder: "good", manifest: TestPlugins.manifestJSON(id: "good"), script: "1")
        try folder.add(folder: "broken", manifest: "{ not json", script: "1")
        try folder.add(folder: "elsewhere", manifest: TestPlugins.manifestJSON(id: "other"), script: "1")
        try folder.add(folder: "noscript", manifest: TestPlugins.manifestJSON(id: "noscript"), script: nil)
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "empty"), withIntermediateDirectories: true
        )
        // A loose file next to the folders is ignored.
        try Data("x".utf8).write(to: folder.url.appending(path: "README.txt"))

        let result = await folder.directory.loadAll()

        #expect(result.plugins.map(\.id) == ["good"])
        #expect(result.plugins.first?.script == "1")
        let issues = Dictionary(uniqueKeysWithValues: result.issues.map { ($0.folder, $0.error) })
        #expect(issues.count == 4)
        #expect(issues["elsewhere"] == .folderMismatch(id: "other", folder: "elsewhere"))
        #expect(issues["noscript"] == .missingScript)
        #expect(issues["empty"] == .missingManifest)
        if case .unreadable = issues["broken"] {} else {
            Issue.record("expected unreadable, got \(String(describing: issues["broken"]))")
        }
    }

    @Test func missingFolderMeansNoPlugins() async {
        let directory = PluginDirectory(url: FileManager.default.temporaryDirectory.appending(path: "nope-\(UUID())"))
        let result = await directory.loadAll()
        #expect(result.plugins.isEmpty)
        #expect(result.issues.isEmpty)
    }

    @Test func refusesHugeScripts() async throws {
        let folder = try TempPluginFolder()
        let big = String(repeating: "x", count: PluginDirectory.maxScriptSize + 1)
        try folder.add(folder: "big", manifest: TestPlugins.manifestJSON(id: "big"), script: big)
        let result = await folder.directory.loadAll()
        #expect(result.plugins.isEmpty)
        #expect(result.issues.first?.error == .fileTooLarge("main.js"))
    }
}

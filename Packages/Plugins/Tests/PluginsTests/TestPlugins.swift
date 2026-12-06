import Foundation
@testable import Plugins

/// Temp plugin folders and in-memory bundles for tests. Never touches the real Plugins folder.
final class TempPluginFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "DualPanePluginTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    var directory: PluginDirectory {
        PluginDirectory(url: url)
    }

    /// Writes `<folder>/manifest.json` (and `main.js` unless `script` is `nil`).
    func add(folder: String, manifest: String, script: String? = "") throws {
        let pluginURL = url.appending(path: folder)
        try FileManager.default.createDirectory(at: pluginURL, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: pluginURL.appending(path: "manifest.json"))
        if let script {
            try Data(script.utf8).write(to: pluginURL.appending(path: "main.js"))
        }
    }
}

enum TestPlugins {
    /// A valid manifest with the given commands (ids) and permissions.
    static func manifestJSON(
        id: String = "sample", commands: [String] = ["run"], permissions: [String] = ["operations"]
    ) -> String {
        let commandList = commands.map { #"{"id": "\#($0)", "title": "Run \#($0)"}"# }.joined(separator: ", ")
        let permissionList = permissions.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        {"id": "\(id)", "name": "Sample \(id)", "version": "1.0", "apiVersion": 1,
         "commands": [\(commandList)], "permissions": [\(permissionList)]}
        """
    }

    static func bundle(
        id: String = "sample", commands: [String] = ["run"], permissions: [String] = ["operations"], script: String
    ) throws -> PluginBundle {
        let manifest = try PluginManifest
            .decode(Data(manifestJSON(id: id, commands: commands, permissions: permissions).utf8))
        return PluginBundle(manifest: manifest, folder: URL(fileURLWithPath: "/tmp/\(id)"), script: script)
    }

    /// A loaded runtime with a short time limit.
    static func runtime(
        commands: [String] = ["run"], permissions: [String] = ["operations"], script: String,
        timeLimit: Duration = .milliseconds(300)
    ) async throws -> PluginRuntime {
        let runtime = try PluginRuntime(
            plugin: bundle(commands: commands, permissions: permissions, script: script), timeLimit: timeLimit
        )
        try await runtime.load()
        return runtime
    }

    static let context = PluginContext(
        activePath: "/left",
        otherPath: "/right",
        selection: ["/left/a.txt", "/left/b.txt"]
    )
}

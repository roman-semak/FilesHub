import Foundation
import os

/// A valid plugin as found on disk: its manifest, folder and script text.
public struct PluginBundle: Sendable, Equatable, Identifiable {
    /// The parsed manifest.
    public let manifest: PluginManifest
    /// The plugin's folder.
    public let folder: URL
    /// The contents of `main.js`.
    public let script: String

    /// Creates a bundle (tests build them in memory).
    public init(manifest: PluginManifest, folder: URL, script: String) {
        self.manifest = manifest
        self.folder = folder
        self.script = script
    }

    /// The plugin id.
    public var id: String {
        manifest.id
    }
}

/// What loading the Plugins folder found.
public struct PluginLoadResult: Sendable, Equatable {
    /// Valid plugins, sorted by name.
    public var plugins: [PluginBundle]
    /// Folders that were skipped, sorted by folder name.
    public var issues: [PluginIssue]
}

/// Reads plugin folders (`<id>/manifest.json` + `<id>/main.js`) from one directory. The directory
/// is injected: the app uses `~/Library/Application Support/DualPane/Plugins`, tests a temp folder.
/// Only reads; plugins are installed by the user in Finder.
public struct PluginDirectory: Sendable {
    /// Largest `manifest.json` accepted.
    static let maxManifestSize = 64 * 1024
    /// Largest `main.js` accepted.
    static let maxScriptSize = 1024 * 1024
    private static let logger = Logger(subsystem: "app.dualpane", category: "plugins")

    /// `~/Library/Application Support/DualPane/Plugins`.
    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "DualPane/Plugins", directoryHint: .isDirectory)
    }

    /// The folder holding one sub-folder per plugin.
    public let url: URL

    /// Creates access to `url`.
    public init(url: URL) {
        self.url = url
    }

    /// Creates the folder if it doesn't exist (for "Reveal Plugins Folder").
    @concurrent
    public func create() async throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Loads every plugin folder. A missing directory means no plugins. `@concurrent` runs it off
    /// the caller's actor, so the UI awaits it without blocking.
    @concurrent
    public func loadAll() async -> PluginLoadResult {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        var plugins: [PluginBundle] = []
        var issues: [PluginIssue] = []
        var seen = Set<String>()
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where Self.isDirectory(folder)
        {
            let name = folder.lastPathComponent
            // `do throws(…)` keeps the error typed, so `catch` gets a PluginManifestError.
            do throws(PluginManifestError) {
                let plugin = try Self.load(folder)
                guard seen.insert(plugin.id).inserted else { throw PluginManifestError.duplicatePluginID(plugin.id) }
                plugins.append(plugin)
            } catch {
                issues.append(PluginIssue(folder: name, error: error))
            }
        }
        if !issues.isEmpty {
            Self.logger.notice("Skipped \(issues.count) invalid plugin folder(s)")
        }
        return PluginLoadResult(
            plugins: plugins
                .sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending },
            issues: issues
        )
    }

    /// Reads one plugin folder.
    static func load(_ folder: URL) throws(PluginManifestError) -> PluginBundle {
        let manifestURL = folder.appending(path: "manifest.json")
        guard let manifestData = try read(manifestURL, limit: maxManifestSize) else { throw .missingManifest }
        let manifest = try PluginManifest.decode(manifestData)
        guard manifest.id == folder.lastPathComponent else {
            throw .folderMismatch(id: manifest.id, folder: folder.lastPathComponent)
        }
        guard let scriptData = try read(folder.appending(path: "main.js"), limit: maxScriptSize),
              let script = String(bytes: scriptData, encoding: .utf8)
        else {
            throw .missingScript
        }
        return PluginBundle(manifest: manifest, folder: folder, script: script)
    }

    /// The file's bytes, `nil` when it doesn't exist or can't be read.
    private static func read(_ file: URL, limit: Int) throws(PluginManifestError) -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= limit else { throw .fileTooLarge(file.lastPathComponent) }
        return try? Data(contentsOf: file)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}

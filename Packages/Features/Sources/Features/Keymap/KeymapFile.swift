import Foundation
import os

/// Where `keymap.json` lives and how it is read and written. The directory is injected, so tests
/// use a temp folder; the app uses `~/Library/Application Support/DualPane`.
public struct KeymapFile: Sendable {
    /// The folder holding `keymap.json`.
    public let directory: URL

    private static let logger = Logger(subsystem: "app.dualpane", category: "keymap")

    /// Creates a file handle for `directory`.
    public init(directory: URL) {
        self.directory = directory
    }

    /// `~/Library/Application Support/DualPane`.
    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("DualPane", isDirectory: true)
    }

    /// The file's URL.
    public var url: URL {
        directory.appendingPathComponent("keymap.json")
    }

    /// Reads the overrides. A missing file means no overrides; an unreadable one is reported and
    /// ignored (never a crash, never overwritten until the user changes something).
    public func load(known: Keymap, reserved: [ReservedShortcut]) -> (KeymapOverrides, [KeymapIssue]) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (KeymapOverrides(), []) }
        let result: (KeymapOverrides, [KeymapIssue])
        do {
            let data = try Data(contentsOf: url)
            result = try KeymapOverrides.decode(data, known: known, reserved: reserved)
        } catch {
            result = (KeymapOverrides(), [.unreadableFile(error.localizedDescription)])
        }
        for issue in result.1 {
            Self.logger.warning("keymap.json: \(issue.localizedDescription, privacy: .public)")
        }
        return result
    }

    /// Writes the overrides atomically (a temp file, then a rename), creating the folder if needed.
    public func save(_ overrides: KeymapOverrides) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try overrides.encoded().write(to: url, options: .atomic)
    }
}

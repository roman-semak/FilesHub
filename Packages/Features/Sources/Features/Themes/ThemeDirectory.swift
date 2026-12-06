import Foundation
import os

/// What loading the Themes folder found: the valid user themes and the files that were skipped.
public struct ThemeLoadResult: Sendable, Equatable {
    /// Valid user themes, sorted by name.
    public var themes: [Theme]
    /// Files that were skipped, sorted by file name.
    public var issues: [ThemeIssue]
}

/// Reads and writes user theme files (`<id>.json`) in one folder. All work happens off the main
/// actor: the methods are `@concurrent`, so awaiting them from the UI never blocks it.
public struct ThemeDirectory: Sendable {
    /// Files larger than this are refused (a theme is a few hundred bytes).
    static let maxFileSize = 256 * 1024
    private static let logger = Logger(subsystem: "app.dualpane", category: "themes")

    /// `~/Library/Application Support/DualPane/Themes`.
    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "DualPane/Themes", directoryHint: .isDirectory)
    }

    /// The folder.
    public let url: URL
    /// Removes a deleted theme's file. The app moves it to the Trash; tests delete it in a temp dir.
    private let remove: @Sendable (URL) throws -> Void

    /// Creates access to `url`. `remove` defaults to moving the file to the Trash.
    public init(url: URL, remove: @escaping @Sendable (URL) throws -> Void = ThemeDirectory.moveToTrash) {
        self.url = url
        self.remove = remove
    }

    /// Moves `file` to the Trash (deleting is never permanent by default).
    public static func moveToTrash(_ file: URL) throws {
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
    }

    /// Loads every `*.json` file. A missing folder is not an error (no user themes yet).
    @concurrent
    public func loadAll() async -> ThemeLoadResult {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        )) ?? []
        var themes: [Theme] = []
        var issues: [ThemeIssue] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            switch Self.load(file) {
            case let .success(theme): themes.append(theme)
            case let .failure(error): issues.append(ThemeIssue(fileName: file.lastPathComponent, error: error))
            }
        }
        if !issues.isEmpty {
            Self.logger.notice("Skipped \(issues.count) invalid theme file(s)")
        }
        return ThemeLoadResult(
            themes: themes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            issues: issues.sorted { $0.fileName < $1.fileName }
        )
    }

    /// Writes `theme` to `<id>.json` atomically (`.atomic` writes a temp file, then renames it), so a
    /// crash never leaves half a file.
    @concurrent
    public func write(_ theme: Theme) async throws(ThemeError) {
        guard !theme.isBuiltIn else { throw .builtInIsReadOnly }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(theme)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: theme.id), options: .atomic)
        } catch {
            throw .fileAccess(reason: error.localizedDescription)
        }
    }

    /// Removes the file of theme `id`.
    @concurrent
    public func delete(id: String) async throws(ThemeError) {
        let file = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw .notFound(id: id) }
        do {
            try remove(file)
        } catch {
            throw .fileAccess(reason: error.localizedDescription)
        }
    }

    /// Creates the folder if needed (before revealing it in Finder).
    @concurrent
    public func createIfNeeded() async throws(ThemeError) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw .fileAccess(reason: error.localizedDescription)
        }
    }

    /// The file of theme `id`.
    public func fileURL(for id: String) -> URL {
        url.appending(path: "\(id).json", directoryHint: .notDirectory)
    }

    /// A file-name-safe id for a theme called `name` that is not in `taken`: "Midnight",
    /// then "Midnight 2", "Midnight 3", ….
    public static func uniqueID(for name: String, taken: Set<String>) -> String {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var stem = name.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        while stem.hasPrefix(".") {
            stem.removeFirst()
        }
        stem = String(stem.prefix(80))
        if stem.isEmpty || stem.hasPrefix(Theme.builtInPrefix) {
            stem = "Theme"
        }
        let lowered = Set(taken.map { $0.lowercased() }) // APFS is case-insensitive by default
        var candidate = stem
        var counter = 2
        while lowered.contains(candidate.lowercased()) {
            candidate = "\(stem) \(counter)"
            counter += 1
        }
        return candidate
    }

    private static func load(_ file: URL) -> Result<Theme, ThemeError> {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxFileSize else {
            return .failure(.invalidFile(detail: String(localized: "The file is too large.", bundle: .module)))
        }
        guard !file.lastPathComponent.hasPrefix(Theme.builtInPrefix) else {
            return .failure(.invalidFile(detail: String(
                localized: "File names starting with “builtin.” are reserved.", bundle: .module
            )))
        }
        do {
            let data = try Data(contentsOf: file)
            var theme = try JSONDecoder().decode(Theme.self, from: data)
            theme.id = file.deletingPathExtension().lastPathComponent
            if theme.name.trimmingCharacters(in: .whitespaces).isEmpty {
                theme.name = theme.id
            }
            return .success(theme)
        } catch let error as DecodingError {
            return .failure(.invalidFile(detail: ThemeDecodingDetail.describe(error)))
        } catch {
            return .failure(.fileAccess(reason: error.localizedDescription))
        }
    }
}

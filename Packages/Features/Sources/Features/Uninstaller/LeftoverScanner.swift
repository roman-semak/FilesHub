import Foundation
import os

/// Finds the files an app left in `~/Library` (and lists the ones in `/Library`).
///
/// It only reads: it lists the direct children of each ``LeftoverLocation`` folder and, for
/// `launchd` folders, reads the property lists. Matching is ``LeftoverMatcher``'s job.
///
/// It reads the local disk with `FileManager` rather than through a `FileSystemProvider`: the
/// uninstaller is about this Mac's own `Library` folders, and removal still goes through the
/// operation engine's Trash.
public struct LeftoverScanner: Sendable {
    /// The home folder whose `Library` is searched. Tests pass a temporary folder.
    public let home: URL
    /// The system `Library` (`/Library`), or `nil` to skip system locations.
    public let systemLibrary: URL?
    /// Where to search.
    public let locations: [LeftoverLocation]

    private static let logger = Logger(subsystem: "app.dualpane", category: "uninstaller")

    /// Creates a scanner.
    public init(
        home: URL,
        systemLibrary: URL? = URL(fileURLWithPath: "/Library", isDirectory: true),
        locations: [LeftoverLocation] = LeftoverLocation.defaults
    ) {
        self.home = home
        self.systemLibrary = systemLibrary
        self.locations = locations
    }

    /// `~/Library` of ``home``.
    public var userLibrary: URL {
        home.appending(path: "Library", directoryHint: .isDirectory)
    }

    /// The folder of `location`, or `nil` for a system location without a system library.
    public func folder(of location: LeftoverLocation) -> URL? {
        switch location.scope {
        case .user: location.folder(in: userLibrary)
        case .system: systemLibrary.map(location.folder(in:))
        }
    }

    /// The app's leftovers, in location order, best matches first within a location.
    /// Folders that don't exist or can't be read are skipped.
    /// - Throws: `CancellationError` when the task is cancelled.
    public func scan(_ app: AppBundleInfo) async throws -> [Leftover] {
        let matcher = LeftoverMatcher(app: app)
        var found: [Leftover] = []
        for location in locations {
            try Task.checkCancellation()
            guard let folder = folder(of: location) else { continue }
            let items = scan(folder, location: location, matcher: matcher)
            found += items.sorted {
                ($0.match, $0.url.lastPathComponent.lowercased()) < ($1.match, $1.url.lastPathComponent.lowercased())
            }
        }
        // The app itself never counts as its own leftover (e.g. an app kept in ~/Library).
        let appPath = app.url.standardizedFileURL.path
        return found.filter { $0.url.standardizedFileURL.path != appPath }
    }

    private func scan(_ folder: URL, location: LeftoverLocation, matcher: LeftoverMatcher) -> [Leftover] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let children: [URL]
        do {
            children = try FileManager().contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)
        } catch {
            // Missing folders are normal; unreadable ones (privacy protection) are skipped.
            Self.logger.debug("Skipping a library folder: \(error.localizedDescription, privacy: .private)")
            return []
        }
        return children.compactMap { child in
            let name = child.lastPathComponent
            guard name != ".DS_Store", name != ".localized" else { return nil }
            var match = matcher.match(name, in: location.kind)
            if location.kind.holdsLaunchdJobs, match != .exact, launchdJobRuns(matcher.app, at: child) {
                match = .exact
            }
            guard let match else { return nil }
            let values = try? child.resourceValues(forKeys: Set(keys))
            // A symlink is removed as a link, never followed.
            let isDirectory = values?.isDirectory == true && values?.isSymbolicLink != true
            return Leftover(url: child, location: location, match: match, isDirectory: isDirectory)
        }
    }

    /// Whether the `launchd` property list at `url` has the app's bundle id as its `Label`, or
    /// runs a program inside the app's bundle.
    func launchdJobRuns(_ app: AppBundleInfo, at url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "plist",
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        let identifier = app.bundleIdentifier.lowercased()
        if let label = (plist["Label"] as? String)?.lowercased(),
           label == identifier || label.hasPrefix(identifier + ".")
        {
            return true
        }
        let appPath = app.url.standardizedFileURL.path + "/"
        let programs = [plist["Program"] as? String, (plist["ProgramArguments"] as? [String])?.first]
        return programs.contains { $0?.hasPrefix(appPath) == true }
    }

    /// The disk space `url` takes: its allocated size, or the total of everything in it for a
    /// folder. Symbolic links are not followed. Runs off the main actor; stops early (returning what
    /// it counted) when the task is cancelled.
    public static func size(of url: URL) async -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
        func allocated(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true
        else { return allocated(url) }
        guard let enumerator = FileManager().enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
            return 0
        }
        var total: Int64 = 0
        var counted = 0
        // `nextObject()` rather than `for in`: NSEnumerator iteration isn't allowed in async code.
        while let child = enumerator.nextObject() as? URL {
            total += allocated(child)
            counted += 1
            if counted.isMultiple(of: 500), Task.isCancelled {
                break
            }
        }
        return total
    }
}

import Core
import Foundation

/// The pinned folders, kept between launches as plain path strings in `UserDefaults`.
/// There is no sandbox, so a path is all that is needed to open the folder again.
public enum PinnedFolders {
    private static let defaultsKey = "sidebar.pinnedFolders"

    /// The folders among `urls` (dropped files are ignored), as paths.
    public static func folders(in urls: [URL]) -> [VFSPath] {
        urls.filter(\.isFileURL).compactMap { url in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue
            else { return nil }
            return try? VFSPath(url.path)
        }
    }

    /// The saved folders that still exist, in the order they were pinned.
    public static func load(from defaults: UserDefaults = .standard) -> [VFSPath] {
        (defaults.stringArray(forKey: defaultsKey) ?? []).compactMap { string in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: string, isDirectory: &isFolder), isFolder.boolValue
            else { return nil }
            return try? VFSPath(string)
        }
    }

    /// Saves the pinned folders.
    public static func save(_ paths: [VFSPath], to defaults: UserDefaults = .standard) {
        defaults.set(paths.map(\.string), forKey: defaultsKey)
    }
}

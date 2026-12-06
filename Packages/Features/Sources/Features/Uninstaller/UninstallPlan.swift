import Foundation

/// What an uninstall will move to the Trash: the reviewed, checked items, and nothing else.
///
/// Building a plan re-checks every item, so a bug elsewhere can't widen what is removed:
/// only the app bundle itself and items directly inside a user ``LeftoverLocation`` folder of
/// `~/Library` are accepted. System (`/Library`) items are never included, even if checked.
public struct UninstallPlan: Sendable, Equatable {
    /// The app.
    public let app: AppBundleInfo
    /// The items to move to the Trash, the app first (if checked), then leftovers in review order.
    public let items: [URL]
    /// Checked leftovers that are left alone because they need admin rights.
    public let leftAlone: [URL]

    /// Builds a plan.
    /// - Parameters:
    ///   - leftovers: everything the scanner found (the review list).
    ///   - checked: what the user left checked; may include `app.url`.
    ///   - scanner: the scanner that found `leftovers`, for its `Library` folders.
    /// - Throws: ``UninstallerError/nothingSelected`` when nothing removable is checked, or
    ///   ``UninstallerError/outsideAllowedLocations(_:)`` for an item no scan could have produced.
    public init(
        app: AppBundleInfo,
        leftovers: [Leftover],
        checked: Set<URL>,
        scanner: LeftoverScanner
    ) throws(UninstallerError) {
        self.app = app
        var items: [URL] = []
        var leftAlone: [URL] = []
        if checked.contains(app.url) {
            guard app.url.pathExtension.lowercased() == "app" else { throw .notAnApplication(app.url) }
            items.append(app.url)
        }
        for leftover in leftovers where checked.contains(leftover.url) {
            guard leftover.isRemovable else {
                leftAlone.append(leftover.url)
                continue
            }
            guard let folder = scanner.folder(of: leftover.location),
                  Self.isDirectChild(leftover.url, of: folder)
            else { throw .outsideAllowedLocations(leftover.url) }
            items.append(leftover.url)
        }
        guard !items.isEmpty else { throw .nothingSelected }
        self.items = Self.removingNested(items)
        self.leftAlone = leftAlone
    }

    /// `url` is directly inside `folder` (not the folder itself, not deeper, no `..` tricks).
    static func isDirectChild(_ url: URL, of folder: URL) -> Bool {
        let child = url.standardizedFileURL
        let name = child.lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return child.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    /// Drops items inside another item of the list (e.g. `Preferences/ByHost/x` when a match in
    /// `Preferences` is a folder), so nothing is trashed twice.
    private static func removingNested(_ items: [URL]) -> [URL] {
        var seen: Set<String> = []
        let paths = items.map(\.standardizedFileURL.path)
        return zip(items, paths).compactMap { item, path in
            let isNested = paths.contains { $0 != path && path.hasPrefix($0 + "/") }
            guard !isNested, seen.insert(path).inserted else { return nil }
            return item
        }
    }
}

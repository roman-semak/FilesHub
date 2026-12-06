import Foundation
import VFS

/// Why an app can't be uninstalled, or why an uninstall could not start.
public enum UninstallerError: Error, Sendable, LocalizedError, Equatable {
    /// The item is not an application bundle (`.app` folder with an `Info.plist`).
    case notAnApplication(URL)
    /// The app has no bundle identifier, so its leftovers can't be found safely.
    case missingBundleIdentifier(URL)
    /// The app is protected and is never uninstalled. See ``UninstallRefusal``.
    case refused(UninstallRefusal)
    /// Nothing is checked.
    case nothingSelected
    /// An item lies outside the places the uninstaller may touch (the app itself and
    /// `~/Library/<location>/…`). This is a safety net: the scanner never produces such items.
    case outsideAllowedLocations(URL)
    /// The file system has no Trash. The uninstaller never deletes permanently.
    case trashUnavailable
    /// A path could not be turned into a file system path. The underlying description is kept.
    case invalidPath(URL)

    public var errorDescription: String? {
        switch self {
        case let .notAnApplication(url):
            String(localized: "“\(url.lastPathComponent)” is not an application.", bundle: .module)
        case let .missingBundleIdentifier(url):
            String(
                localized: "“\(url.lastPathComponent)” has no bundle identifier, so its files can’t be found safely.",
                bundle: .module
            )
        case let .refused(refusal):
            refusal.message
        case .nothingSelected:
            String(localized: "Nothing is selected.", bundle: .module)
        case let .outsideAllowedLocations(url):
            String(
                localized: "“\(url.lastPathComponent)” is outside the folders the uninstaller may change.",
                bundle: .module
            )
        case .trashUnavailable:
            String(localized: "This disk has no Trash. Uninstalling only moves items to the Trash.", bundle: .module)
        case let .invalidPath(url):
            String(localized: "“\(url.lastPathComponent)” has a path that can’t be used.", bundle: .module)
        }
    }
}

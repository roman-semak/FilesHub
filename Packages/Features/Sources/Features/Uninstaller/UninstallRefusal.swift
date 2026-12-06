import Foundation

/// Why an app is never uninstalled, whatever the user picks.
public enum UninstallRefusal: Sendable, Equatable {
    /// An Apple app (`com.apple.*`): part of macOS, or reinstalled by it.
    case appleApp(name: String)
    /// The app lives in `/System`, which is read-only anyway.
    case systemApp(name: String)
    /// The app is DualPane itself.
    case isSelf(name: String)
    /// The app is running. It has to be quit first, so it doesn't recreate the files being removed
    /// or lose unsaved work.
    case isRunning(name: String)

    /// What the user is told.
    public var message: String {
        switch self {
        case let .appleApp(name):
            String(localized: "“\(name)” is an Apple app and can’t be uninstalled.", bundle: .module)
        case let .systemApp(name):
            String(localized: "“\(name)” is part of macOS and can’t be uninstalled.", bundle: .module)
        case let .isSelf(name):
            String(localized: "“\(name)” can’t uninstall itself.", bundle: .module)
        case let .isRunning(name):
            String(localized: "“\(name)” is running. Quit it, then try again.", bundle: .module)
        }
    }

    /// Whether quitting the app would lift the refusal.
    public var isRunningApp: Bool {
        if case .isRunning = self {
            return true
        }
        return false
    }

    /// The refusal for `app`, or `nil` when it may be uninstalled.
    ///
    /// Checked in order of permanence: a running Apple app is refused as an Apple app, so the user
    /// isn't told to quit something that can never be removed.
    /// - Parameters:
    ///   - ownBundleIdentifier: DualPane's bundle id (`Bundle.main.bundleIdentifier`).
    ///   - ownBundleURL: DualPane's bundle (`Bundle.main.bundleURL`).
    ///   - isRunning: whether an instance of the app is running (`NSRunningApplication`).
    public static func check(
        _ app: AppBundleInfo,
        ownBundleIdentifier: String?,
        ownBundleURL: URL?,
        isRunning: Bool
    ) -> UninstallRefusal? {
        let path = app.url.standardizedFileURL.resolvingSymlinksInPath().path
        if path == "/System" || path.hasPrefix("/System/") {
            return .systemApp(name: app.name)
        }
        if app.bundleIdentifier.lowercased().hasPrefix("com.apple.") {
            return .appleApp(name: app.name)
        }
        let isOwnID = ownBundleIdentifier.map { $0.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame }
        let isOwnURL = ownBundleURL.map { $0.standardizedFileURL.resolvingSymlinksInPath().path == path }
        if isOwnID == true || isOwnURL == true {
            return .isSelf(name: app.name)
        }
        if isRunning {
            return .isRunning(name: app.name)
        }
        return nil
    }
}

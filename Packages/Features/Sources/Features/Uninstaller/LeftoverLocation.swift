import Foundation

/// A `Library` folder where apps leave files behind.
public struct LeftoverLocation: Sendable, Hashable, Identifiable {
    /// What the folder holds; it decides how names are matched.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case applicationSupport, caches, preferences, preferencesByHost, containers, groupContainers
        case savedApplicationState, logs, httpStorages, webKit, cookies, launchAgents, applicationScripts
        case launchDaemons, privilegedHelperTools

        /// Folders of `launchd` property lists, matched by their `Label` and `Program` too.
        var holdsLaunchdJobs: Bool {
            self == .launchAgents || self == .launchDaemons
        }
    }

    /// Whose library the folder is in.
    public enum Scope: String, Sendable, Hashable {
        /// `~/Library`: items are moved to the Trash when checked.
        case user
        /// `/Library`: shown so the user knows, but never changed (it needs admin rights).
        case system
    }

    /// What the folder holds.
    public let kind: Kind
    /// Whose library it is in.
    public let scope: Scope
    /// The path below `Library`, e.g. `Application Support` or `Preferences/ByHost`.
    public let relativePath: String

    /// Unique per scope and path.
    public var id: String {
        "\(scope.rawValue):\(relativePath)"
    }

    /// Creates a location.
    public init(_ kind: Kind, scope: Scope = .user, relativePath: String) {
        self.kind = kind
        self.scope = scope
        self.relativePath = relativePath
    }

    /// The folder inside `library` (`~/Library` or `/Library`).
    public func folder(in library: URL) -> URL {
        library.appending(path: relativePath, directoryHint: .isDirectory)
    }

    /// The folder as the user knows it, e.g. `~/Library/Caches` or `/Library/LaunchDaemons`.
    public var displayPath: String {
        (scope == .user ? "~/Library/" : "/Library/") + relativePath
    }

    /// The `~/Library` folders that are searched by default.
    public static let userDefaults: [LeftoverLocation] = [
        LeftoverLocation(.applicationSupport, relativePath: "Application Support"),
        LeftoverLocation(.caches, relativePath: "Caches"),
        LeftoverLocation(.preferences, relativePath: "Preferences"),
        LeftoverLocation(.preferencesByHost, relativePath: "Preferences/ByHost"),
        LeftoverLocation(.containers, relativePath: "Containers"),
        LeftoverLocation(.groupContainers, relativePath: "Group Containers"),
        LeftoverLocation(.savedApplicationState, relativePath: "Saved Application State"),
        LeftoverLocation(.logs, relativePath: "Logs"),
        LeftoverLocation(.httpStorages, relativePath: "HTTPStorages"),
        LeftoverLocation(.webKit, relativePath: "WebKit"),
        LeftoverLocation(.cookies, relativePath: "Cookies"),
        LeftoverLocation(.launchAgents, relativePath: "LaunchAgents"),
        LeftoverLocation(.applicationScripts, relativePath: "Application Scripts"),
    ]

    /// The `/Library` folders that are listed (read-only) by default.
    public static let systemDefaults: [LeftoverLocation] = [
        LeftoverLocation(.applicationSupport, scope: .system, relativePath: "Application Support"),
        LeftoverLocation(.caches, scope: .system, relativePath: "Caches"),
        LeftoverLocation(.preferences, scope: .system, relativePath: "Preferences"),
        LeftoverLocation(.logs, scope: .system, relativePath: "Logs"),
        LeftoverLocation(.launchAgents, scope: .system, relativePath: "LaunchAgents"),
        LeftoverLocation(.launchDaemons, scope: .system, relativePath: "LaunchDaemons"),
        LeftoverLocation(.privilegedHelperTools, scope: .system, relativePath: "PrivilegedHelperTools"),
    ]

    /// Every default location, user ones first.
    public static let defaults = userDefaults + systemDefaults
}

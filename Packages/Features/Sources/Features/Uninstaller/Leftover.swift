import Foundation

/// How sure the scanner is that an item belongs to the app.
public enum LeftoverMatch: String, Sendable, Hashable, Comparable {
    /// Named exactly after the bundle id (`com.foo.app`, `com.foo.app.plist`, a team-prefixed
    /// group container of the app, or a `launchd` job that runs the app).
    case exact
    /// Named after a bundle id below the app's (`com.foo.app.helper`): its helpers and extensions.
    case related
    /// Only the app's name appears as a whole word (`Notes Backup` for “Notes”), or a group
    /// container of the same team. Could belong to another app: unchecked by default.
    case probable

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.order < rhs.order
    }

    private var order: Int {
        switch self {
        case .exact: 0
        case .related: 1
        case .probable: 2
        }
    }
}

/// A file or folder an app left in a `Library` folder.
public struct Leftover: Sendable, Hashable, Identifiable {
    /// The item.
    public let url: URL
    /// The `Library` folder it is in.
    public let location: LeftoverLocation
    /// How it was matched.
    public let match: LeftoverMatch
    /// Whether it is a folder (its size is the size of everything in it).
    public let isDirectory: Bool

    /// The item's URL.
    public var id: URL {
        url
    }

    /// Creates a leftover.
    public init(url: URL, location: LeftoverLocation, match: LeftoverMatch, isDirectory: Bool) {
        self.url = url
        self.location = location
        self.match = match
        self.isDirectory = isDirectory
    }

    /// Whether the uninstaller may move it to the Trash. Items in `/Library` need admin rights:
    /// they are only listed.
    public var isRemovable: Bool {
        location.scope == .user
    }

    /// Whether it starts checked in the review: removable and not merely “probable”.
    public var isCheckedByDefault: Bool {
        isRemovable && match != .probable
    }
}

import Foundation

/// The commands last run from the palette, newest first, kept in `UserDefaults` between launches.
/// Only command ids are stored (never paths of files or servers).
@MainActor
public final class CommandRecents {
    /// The `UserDefaults` key.
    static let key = "commandPalette.recents"

    /// How many ids are kept.
    public let limit: Int
    private let defaults: UserDefaults

    /// Creates the list on `defaults` (tests pass their own suite).
    public init(defaults: UserDefaults = .standard, limit: Int = 20) {
        self.defaults = defaults
        self.limit = limit
    }

    /// Ids of recently run commands, newest first.
    public var ids: [String] {
        defaults.stringArray(forKey: Self.key) ?? []
    }

    /// Moves `id` to the front, dropping the oldest beyond ``limit``.
    public func record(_ id: String) {
        var updated = ids.filter { $0 != id }
        updated.insert(id, at: 0)
        defaults.set(Array(updated.prefix(limit)), forKey: Self.key)
    }

    /// Position of `id` in the list (0 = most recent), or `nil`.
    public func rank(of id: String) -> Int? {
        ids.firstIndex(of: id)
    }
}

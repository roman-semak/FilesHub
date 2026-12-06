import Foundation

/// Which plugins the user turned on, kept in `UserDefaults` (only plugin ids). A plugin that isn't
/// listed never runs: everything is off until the user enables it in Settings ▸ Plugins.
public struct PluginEnablement: @unchecked Sendable {
    // `@unchecked`: `UserDefaults` is documented as thread-safe but isn't marked `Sendable`.

    /// The `UserDefaults` key.
    public static let key = "plugins.enabled"
    private let defaults: UserDefaults

    /// Creates the store on `defaults` (tests pass their own suite).
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Ids of the enabled plugins.
    public var enabledIDs: Set<String> {
        Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    /// Whether `id` is enabled.
    public func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    /// Turns `id` on or off.
    public func setEnabled(_ enabled: Bool, for id: String) {
        var ids = enabledIDs
        if enabled {
            ids.insert(id)
        } else {
            ids.remove(id)
        }
        defaults.set(ids.sorted(), forKey: Self.key)
    }
}

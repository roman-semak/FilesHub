import Foundation

/// Decides whether the welcome window opens by itself: once per major version of the app.
///
/// The major version of the last welcome shown is stored under ``lastShownMajorVersionKey``. A new
/// install (nothing stored) or an update to a higher major version shows it again; minor updates
/// and downgrades don't. Help ▸ Welcome to DualPane… opens it at any time.
public struct OnboardingSchedule {
    /// The `UserDefaults` key holding the major version (an `Int`) the welcome was last shown for.
    public static let lastShownMajorVersionKey = "onboarding.lastShownMajorVersion"

    private let defaults: UserDefaults
    /// The major version of the running app (`0` for `0.1.0`).
    public let majorVersion: Int

    /// Creates the schedule for `appVersion` (`CFBundleShortVersionString`, e.g. `"1.2.3"`).
    /// An unreadable version counts as `0`.
    public init(defaults: UserDefaults = .standard, appVersion: String?) {
        self.defaults = defaults
        majorVersion = Self.majorVersion(of: appVersion)
    }

    /// `true` if the welcome window wasn't shown for this major version yet.
    public var isDue: Bool {
        // `object(forKey:)` tells "never stored" apart from a stored 0, which `integer(forKey:)` can't.
        guard let shown = defaults.object(forKey: Self.lastShownMajorVersionKey) as? Int else { return true }
        return shown < majorVersion
    }

    /// Records that the welcome window was shown for this major version.
    public func markShown() {
        defaults.set(majorVersion, forKey: Self.lastShownMajorVersionKey)
    }

    /// The leading number of a version string: `"2.0.1"` → 2, `"3"` → 3, `nil` or `"beta"` → 0.
    static func majorVersion(of version: String?) -> Int {
        guard let first = version?.split(separator: ".").first else { return 0 }
        return Int(first.trimmingCharacters(in: .whitespaces)) ?? 0
    }
}

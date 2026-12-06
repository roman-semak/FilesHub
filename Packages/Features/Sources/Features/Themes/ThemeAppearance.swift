import Foundation

/// Which macOS appearance a theme's panes use. It is also the theme's base: colors, font and
/// density a theme file leaves out come from the built-in theme of the same appearance.
public enum ThemeAppearance: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    /// Follows the system's light/dark setting.
    case system
    /// Always light (Aqua).
    case light
    /// Always dark (Dark Aqua).
    case dark

    public var id: String {
        rawValue
    }

    /// The name shown in Settings.
    public var title: String {
        switch self {
        case .system: String(localized: "Follow system", bundle: .module)
        case .light: String(localized: "Light", bundle: .module)
        case .dark: String(localized: "Dark", bundle: .module)
        }
    }
}

import Foundation

/// Terminal apps "Open in Terminal" can use. The user picks one in Settings.
public enum TerminalApp: String, CaseIterable, Identifiable, Sendable {
    /// Apple's Terminal (always installed).
    case terminal
    /// iTerm2.
    case iTerm2
    /// Ghostty.
    case ghostty
    /// Warp.
    case warp

    /// The `UserDefaults` key of the user's choice (the raw value of a case).
    public static let preferenceKey = "terminalApp"
    /// The choice when the user hasn't picked one.
    public static let defaultApp = TerminalApp.terminal

    public var id: String {
        rawValue
    }

    /// The app's bundle identifier, used to find it with Launch Services.
    public var bundleIdentifier: String {
        switch self {
        case .terminal: "com.apple.Terminal"
        case .iTerm2: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        case .warp: "dev.warp.Warp-Stable"
        }
    }

    /// The app's name (product names aren't translated).
    public var displayName: String {
        switch self {
        case .terminal: String(localized: "Terminal", bundle: .module)
        case .iTerm2: "iTerm2"
        case .ghostty: "Ghostty"
        case .warp: "Warp"
        }
    }

    /// The saved choice, or ``defaultApp`` if none (or an unknown one) is saved.
    public static func preferred(in defaults: UserDefaults) -> TerminalApp {
        defaults.string(forKey: preferenceKey).flatMap(TerminalApp.init(rawValue:)) ?? defaultApp
    }
}

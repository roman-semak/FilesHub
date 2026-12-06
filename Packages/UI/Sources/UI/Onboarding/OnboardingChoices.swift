import Foundation

/// The keyboard style picked in the welcome window. The raw values are what is stored under
/// ``UserDefaultsOnboardingPreferences/keymapPresetKey`` (`keymap.preset`), which the keymap reads.
public enum OnboardingKeymapChoice: String, CaseIterable, Sendable {
    /// F3 view, F5 copy, F7 new folder, Tab switches panes.
    case totalCommander
    /// Mac-standard keys first: Return renames, ⌘↓ opens, ⌘⌫ moves to the Trash.
    case finderLike
}

/// The appearance picked in the welcome window. The raw values are what is stored under
/// ``UserDefaultsOnboardingPreferences/themeKey`` (`appearance.theme`), which the theme store reads.
public enum OnboardingThemeChoice: String, CaseIterable, Sendable {
    /// Follow the system's light / dark setting.
    case system
    /// Always light.
    case light
    /// Always dark.
    case dark
}

/// Stores the keyboard style. A protocol so the welcome window doesn't depend on the keymap module.
@MainActor
public protocol KeymapPresetChoosing: AnyObject {
    /// The stored choice, or `nil` if the user never picked one.
    var keymapChoice: OnboardingKeymapChoice? { get }
    /// Stores `choice`.
    func chooseKeymap(_ choice: OnboardingKeymapChoice)
}

/// Stores the appearance. A protocol so the welcome window doesn't depend on the theme module.
@MainActor
public protocol ThemeChoosing: AnyObject {
    /// The stored choice, or `nil` if the user never picked one.
    var themeChoice: OnboardingThemeChoice? { get }
    /// Stores `choice`.
    func chooseTheme(_ choice: OnboardingThemeChoice)
}

/// Both choices in `UserDefaults`. Unknown stored values (from a newer build) read as `nil`.
@MainActor
public final class UserDefaultsOnboardingPreferences: KeymapPresetChoosing, ThemeChoosing {
    /// The key for the keyboard style: `"totalCommander"` or `"finderLike"`.
    public static let keymapPresetKey = "keymap.preset"
    /// The key for the appearance: `"system"`, `"light"` or `"dark"`.
    public static let themeKey = "appearance.theme"

    private let defaults: UserDefaults

    /// Creates the store on `defaults` (tests pass a private suite).
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var keymapChoice: OnboardingKeymapChoice? {
        defaults.string(forKey: Self.keymapPresetKey).flatMap(OnboardingKeymapChoice.init(rawValue:))
    }

    public func chooseKeymap(_ choice: OnboardingKeymapChoice) {
        defaults.set(choice.rawValue, forKey: Self.keymapPresetKey)
    }

    public var themeChoice: OnboardingThemeChoice? {
        defaults.string(forKey: Self.themeKey).flatMap(OnboardingThemeChoice.init(rawValue:))
    }

    public func chooseTheme(_ choice: OnboardingThemeChoice) {
        defaults.set(choice.rawValue, forKey: Self.themeKey)
    }
}

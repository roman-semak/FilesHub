import Foundation

/// The pages of the welcome window, in the order they are shown.
public enum OnboardingPage: Int, CaseIterable, Sendable {
    /// What DualPane is.
    case welcome
    /// Why Full Disk Access is needed, and how to grant it.
    case fullDiskAccess
    /// Total Commander or Finder-like keys.
    case keyboard
    /// System, light or dark appearance.
    case theme
    /// The core keys.
    case tour

    /// The page after this one, or `nil` on the last page.
    var next: OnboardingPage? {
        OnboardingPage(rawValue: rawValue + 1)
    }

    /// The page before this one, or `nil` on the first page.
    var previous: OnboardingPage? {
        OnboardingPage(rawValue: rawValue - 1)
    }

    /// A short name for the page indicator (VoiceOver reads it too).
    var title: String {
        switch self {
        case .welcome: String(localized: "Welcome", bundle: .module)
        case .fullDiskAccess: String(localized: "Full Disk Access", bundle: .module)
        case .keyboard: String(localized: "Keyboard", bundle: .module)
        case .theme: String(localized: "Appearance", bundle: .module)
        case .tour: String(localized: "Core Keys", bundle: .module)
        }
    }
}

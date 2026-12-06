import Foundation

/// Keeps user colors readable. A custom text color whose contrast against its background is too
/// low is replaced by the system color of its slot; if even the system text color can't be read on
/// a custom background, the backgrounds fall back to system colors too.
///
/// The minimum is low by default (only colors that are close to invisible are replaced) and the
/// WCAG AA ratio for normal text when the user turned on "Increase contrast".
public enum ThemeContrast {
    /// Minimum ratio without "Increase contrast": below it, text is practically invisible.
    public static let minimumRatio = 1.5
    /// Minimum ratio with "Increase contrast" (WCAG 2 AA for normal text).
    public static let increasedContrastRatio = 4.5

    /// The ratio text must reach.
    public static func requiredRatio(increaseContrast: Bool) -> Double {
        increaseContrast ? increasedContrastRatio : minimumRatio
    }

    /// Returns `theme` with unreadable custom colors replaced by ``ThemeColor/system``.
    ///
    /// - Parameter resolve: the concrete sRGB value of a slot's color as it will be drawn (system
    ///   colors depend on the appearance, so the caller resolves them); `nil` skips the check.
    public static func adjusted(
        _ theme: Theme,
        increaseContrast: Bool,
        resolve: (ThemeColorRole, ThemeColor) -> RGBAColor?
    ) -> Theme {
        let required = requiredRatio(increaseContrast: increaseContrast)
        var adjusted = theme
        func readable(_ role: ThemeColorRole, as color: ThemeColor, in colors: ThemeColors) -> Bool {
            guard let foreground = resolve(role, color),
                  let background = resolve(role.contrastBackground, colors[role.contrastBackground])
            else { return true }
            return RGBAColor.contrastRatio(foreground, background) >= required
        }
        for role in ThemeColorRole.allCases where role.isForeground && theme.colors[role] != .system {
            if !readable(role, as: theme.colors[role], in: theme.colors) {
                adjusted.colors[role] = .system
            }
        }
        // Even the system text color fails: the custom background is the problem.
        for role in [ThemeColorRole.text, .markedText]
            where adjusted.colors[role] == .system && !readable(role, as: .system, in: adjusted.colors)
        {
            adjusted.colors[role.contrastBackground] = .system
            if role == .text {
                adjusted.colors[.rowStripe] = .system
            }
        }
        return adjusted
    }
}

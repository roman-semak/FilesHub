import AppKit
import Features
import SwiftUI

/// A ``Theme`` ready for drawing: AppKit colors, fonts and row height. The theme inside has
/// already been through the contrast check (``ThemeController``).
///
/// System slots map to dynamic `NSColor`s (`labelColor`, `selectedContentBackgroundColor`, …):
/// they re-resolve by themselves when light/dark mode, the accent color or "Increase contrast"
/// change, so only custom colors are fixed values.
public struct PaneTheme: Equatable, Sendable {
    /// The theme being drawn.
    public let theme: Theme

    /// "Follow system": what panes look like without any theme.
    public static let standard = PaneTheme(theme: .followSystem)

    /// Creates a drawable theme. Pass a theme that went through ``ThemeContrast`` first.
    public init(theme: Theme) {
        self.theme = theme
    }

    /// The same theme with the font `factor` times as big (the list's zoom), in whole points within the allowed range.
    func scaled(by factor: Double) -> PaneTheme {
        guard abs(factor - 1) > 0.001 else { return self }
        var scaled = theme
        scaled.font.size = (theme.font.size * factor).rounded()
        return PaneTheme(theme: scaled)
    }

    /// The AppKit color of `role`.
    func color(_ role: ThemeColorRole) -> NSColor {
        Self.nsColor(theme.colors[role], role: role)
    }

    /// The AppKit color of `color` in slot `role`.
    static func nsColor(_ color: ThemeColor, role: ThemeColorRole) -> NSColor {
        guard let custom = color.custom else { return systemColor(role) }
        return NSColor(srgbRed: custom.red, green: custom.green, blue: custom.blue, alpha: custom.alpha)
    }

    /// The SwiftUI color of `role` (for the path bar and the Settings preview).
    func swiftUIColor(_ role: ThemeColorRole) -> Color {
        Color(nsColor: color(role))
    }

    /// The system color of each slot; these are the colors the panes used before themes existed.
    static func systemColor(_ role: ThemeColorRole) -> NSColor {
        switch role {
        case .background: .controlBackgroundColor
        case .rowStripe: NSColor.alternatingContentBackgroundColors.last ?? .controlBackgroundColor
        case .text: .labelColor
        case .secondaryText, .hiddenText: .secondaryLabelColor
        case .selection, .cursorRow: .selectedContentBackgroundColor
        case .markedText: .alternateSelectedControlTextColor
        default: gitSystemColor(role)
        }
    }

    private static func gitSystemColor(_ role: ThemeColorRole) -> NSColor {
        switch role {
        case .gitModified: .systemOrange
        case .gitAdded: .systemGreen
        case .gitDeleted: .systemRed
        case .gitRenamed: .systemBlue
        case .gitUntracked: .systemTeal
        case .gitConflicted: .systemPurple
        default: .tertiaryLabelColor
        }
    }

    /// The font of file names.
    var font: NSFont {
        let size = CGFloat(theme.font.size)
        if let name = theme.font.name,
           let font = NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size)
        {
            return font
        }
        return .systemFont(ofSize: size)
    }

    /// The font of the size and date columns: digits of equal width so numbers line up.
    var secondaryFont: NSFont {
        guard theme.font.name != nil else {
            return .monospacedDigitSystemFont(ofSize: CGFloat(theme.font.size), weight: .regular)
        }
        return font
    }

    /// Row height from the font's line height and the density.
    var rowHeight: CGFloat {
        let font = font
        let lineHeight = font.ascender - font.descender + font.leading
        return CGFloat(theme.density.rowHeight(lineHeight: Double(lineHeight)))
    }

    /// The appearance panes are drawn in; `nil` follows the window (and so the system).
    var appearance: NSAppearance? {
        switch theme.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// The SwiftUI color scheme matching ``appearance``; `nil` follows the window.
    var colorScheme: ColorScheme? {
        switch theme.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Whether marked and cursor rows use AppKit's own selection drawing.
    var usesSystemSelection: Bool {
        theme.colors[.selection] == .system && theme.colors[.cursorRow] == .system
    }

    /// The custom stripe color, or `nil` when AppKit's own alternating rows are used.
    var customStripe: NSColor? {
        theme.colors[.background] == .system && theme.colors[.rowStripe] == .system ? nil : color(.rowStripe)
    }
}

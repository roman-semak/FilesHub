import Foundation

/// How much vertical room pane rows get.
public enum RowDensity: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    /// Tight rows, more of them on screen.
    case compact
    /// The macOS default.
    case regular
    /// Roomier rows.
    case comfortable

    public var id: String {
        rawValue
    }

    /// Points added above and below the text.
    var padding: Double {
        switch self {
        case .compact: 1
        case .regular: 4
        case .comfortable: 8
        }
    }

    /// Row height for a font of `lineHeight` points: the text plus padding, never below 16 pt
    /// (the icon size). With the default 13 pt system font (line height ~16 pt), `.regular` gives
    /// the 20 pt rows the panes always had.
    public func rowHeight(lineHeight: Double) -> Double {
        max(16, (lineHeight + padding).rounded(.up))
    }

    /// The name shown in Settings.
    public var title: String {
        switch self {
        case .compact: String(localized: "Compact", bundle: .module)
        case .regular: String(localized: "Regular", bundle: .module)
        case .comfortable: String(localized: "Comfortable", bundle: .module)
        }
    }
}

import Foundation

/// One color slot of a theme: either the macOS system color for that slot (which follows light/dark
/// mode, accent color and "Increase contrast" by itself) or a fixed sRGB color.
///
/// In JSON it is a single string: `"system"` or `"#RRGGBB"` / `"#RRGGBBAA"`.
public enum ThemeColor: Sendable, Hashable, Codable {
    /// The semantic system color of the slot (see ``ThemeColorRole``). Built-in themes use only this.
    case system
    /// A fixed color chosen by the user.
    case custom(RGBAColor)

    /// The JSON spelling of ``system``.
    public static let systemKeyword = "system"

    /// Parses `"system"` or a hex color; `nil` for anything else.
    public init?(string: String) {
        if string.trimmingCharacters(in: .whitespaces).lowercased() == Self.systemKeyword {
            self = .system
        } else if let color = RGBAColor(hex: string) {
            self = .custom(color)
        } else {
            return nil
        }
    }

    /// The JSON spelling.
    public var string: String {
        switch self {
        case .system: Self.systemKeyword
        case let .custom(color): color.hex
        }
    }

    /// The fixed color, or `nil` for ``system``.
    public var custom: RGBAColor? {
        if case let .custom(color) = self {
            return color
        }
        return nil
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let color = ThemeColor(string: text) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                // Shown to the user in Settings (see ThemeDecodingDetail), so it is localized.
                debugDescription: String(
                    localized: "“\(text)” is not a color. Use “system”, “#RRGGBB” or “#RRGGBBAA”.", bundle: .module
                )
            )
        }
        self = color
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}

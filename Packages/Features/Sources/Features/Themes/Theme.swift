import Foundation

/// How file panes look: colors, font and row density.
///
/// A user theme is a JSON file in the Themes folder (see ``ThemeStore``); its file name (without
/// `.json`) is its ``id``. Every key is optional; what a file leaves out comes from the built-in
/// theme named by `base`:
///
/// ```json
/// {
///   "name": "Midnight",
///   "base": "dark",
///   "colors": { "text": "#E6E6E6", "selection": "#2D4F7C", "gitModified": "system" },
///   "font": { "name": "Menlo", "size": 12 },
///   "density": "compact"
/// }
/// ```
public struct Theme: Sendable, Hashable, Identifiable, Codable {
    /// Prefix of built-in theme ids; user theme ids never start with it.
    public static let builtInPrefix = "builtin."

    /// Stable id: `builtin.…` for built-ins, the file name for user themes. Not stored in the file.
    public var id: String
    /// Name shown in Settings.
    public var name: String
    /// Light, dark or following the system; also the base for missing keys.
    public var appearance: ThemeAppearance
    /// Pane colors.
    public var colors: ThemeColors
    /// Pane font.
    public var font: ThemeFont
    /// Row height setting.
    public var density: RowDensity

    /// Creates a theme.
    public init(
        id: String,
        name: String,
        appearance: ThemeAppearance = .system,
        colors: ThemeColors = .system,
        font: ThemeFont = .system,
        density: RowDensity = .regular
    ) {
        self.id = id
        self.name = name
        self.appearance = appearance
        self.colors = colors
        self.font = font
        self.density = density
    }

    /// Whether this is one of the read-only built-in themes.
    public var isBuiltIn: Bool {
        id.hasPrefix(Self.builtInPrefix)
    }

    // MARK: Built-ins

    /// "Follow system": system colors in the system's light/dark appearance. The default theme.
    public static let followSystem = Theme(
        id: "builtin.system", name: String(localized: "Follow system", bundle: .module), appearance: .system
    )
    /// Light: system colors, always in the light appearance.
    public static let light = Theme(
        id: "builtin.light",
        name: String(localized: "Light", bundle: .module),
        appearance: .light
    )
    /// Dark: system colors, always in the dark appearance.
    public static let dark = Theme(
        id: "builtin.dark",
        name: String(localized: "Dark", bundle: .module),
        appearance: .dark
    )

    /// The built-in themes, in the order Settings lists them.
    public static let builtIns: [Theme] = [followSystem, light, dark]

    /// The built-in theme a file with this `base` starts from.
    public static func base(for appearance: ThemeAppearance) -> Theme {
        switch appearance {
        case .system: followSystem
        case .light: light
        case .dark: dark
        }
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case name, base, colors, font, density
    }

    /// Decodes a theme file. Missing keys take the base theme's values; the id is left empty for
    /// the store to fill in from the file name. Wrong types or unknown color strings throw.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let appearance = try container.decodeIfPresent(ThemeAppearance.self, forKey: .base) ?? .system
        let base = Self.base(for: appearance)
        try self.init(
            id: "",
            name: container.decodeIfPresent(String.self, forKey: .name) ?? "",
            appearance: appearance,
            colors: container.contains(.colors)
                ? ThemeColors(from: container.superDecoder(forKey: .colors), base: base.colors)
                : base.colors,
            font: container.contains(.font)
                ? ThemeFont(from: container.superDecoder(forKey: .font), base: base.font)
                : base.font,
            density: container.decodeIfPresent(RowDensity.self, forKey: .density) ?? base.density
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(appearance, forKey: .base)
        try container.encode(colors, forKey: .colors)
        try container.encode(font, forKey: .font)
        try container.encode(density, forKey: .density)
    }
}

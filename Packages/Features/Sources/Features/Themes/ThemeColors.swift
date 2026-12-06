import Foundation

/// The full set of a theme's colors. Every role always has a value: a role missing from a theme
/// file takes the base theme's value (``ThemeColor/system`` for the built-ins).
///
/// In JSON it is an object keyed by ``ThemeColorRole`` raw values. Unknown keys are ignored, so a
/// file written by a newer version still loads.
public struct ThemeColors: Sendable, Hashable, Codable {
    private var values: [ThemeColorRole: ThemeColor]

    /// All roles set to ``ThemeColor/system``.
    public static let system = ThemeColors()

    /// Creates colors; roles not in `values` are ``ThemeColor/system``.
    public init(_ values: [ThemeColorRole: ThemeColor] = [:]) {
        self.values = values
    }

    /// The color of `role`.
    public subscript(role: ThemeColorRole) -> ThemeColor {
        get { values[role] ?? .system }
        set { values[role] = newValue == .system ? nil : newValue }
    }

    /// Whether every role uses the system color.
    public var isAllSystem: Bool {
        values.isEmpty
    }

    /// Decodes the colors a file sets, on top of `base` for the ones it leaves out.
    init(from decoder: any Decoder, base: ThemeColors) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        var colors = base
        for key in container.allKeys {
            guard let role = ThemeColorRole(rawValue: key.stringValue) else { continue }
            colors[role] = try container.decode(ThemeColor.self, forKey: key)
        }
        self = colors
    }

    public init(from decoder: any Decoder) throws {
        try self.init(from: decoder, base: .system)
    }

    /// Writes every role (system ones too), so a saved file documents all the keys it can hold.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for role in ThemeColorRole.allCases {
            try container.encode(self[role], forKey: AnyKey(role.rawValue))
        }
    }
}

/// A coding key made from any string: the JSON keys of ``ThemeColors`` are role names.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? {
        nil
    }

    init(_ string: String) {
        stringValue = string
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}

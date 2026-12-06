import Foundation

/// The font of pane rows. `name` is a font family (e.g. `"Menlo"`); `nil` means the system font.
public struct ThemeFont: Sendable, Hashable, Codable {
    /// Allowed sizes in points; values outside are clamped.
    public static let sizeRange: ClosedRange<Double> = 9 ... 24
    /// The size macOS uses for regular controls.
    public static let defaultSize: Double = 13

    /// The system font at the default size.
    public static let system = ThemeFont()

    /// Font family name, or `nil` for the system font.
    public var name: String?
    /// Size in points, within ``sizeRange``.
    public var size: Double {
        didSet { size = Self.clamped(size) }
    }

    /// Creates a font description; the size is clamped to ``sizeRange``.
    public init(name: String? = nil, size: Double = ThemeFont.defaultSize) {
        let trimmed = name?.trimmingCharacters(in: .whitespaces)
        self.name = trimmed?.isEmpty == false ? trimmed : nil
        self.size = Self.clamped(size)
    }

    private enum CodingKeys: String, CodingKey {
        case name, size
    }

    /// Decodes the keys a file sets, on top of `base`.
    init(from decoder: any Decoder, base: ThemeFont) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decodeIfPresent(String.self, forKey: .name)
        let size = try container.decodeIfPresent(Double.self, forKey: .size)
        self.init(name: name ?? base.name, size: size ?? base.size)
    }

    public init(from decoder: any Decoder) throws {
        try self.init(from: decoder, base: .system)
    }

    private static func clamped(_ size: Double) -> Double {
        size.isFinite ? min(max(size, sizeRange.lowerBound), sizeRange.upperBound) : defaultSize
    }
}

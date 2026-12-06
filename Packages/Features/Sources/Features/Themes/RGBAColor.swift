import Foundation

/// A color in the sRGB space, components 0...1. Theme files store it as `#RRGGBB` or `#RRGGBBAA`.
public struct RGBAColor: Sendable, Hashable {
    /// Red, 0...1.
    public var red: Double
    /// Green, 0...1.
    public var green: Double
    /// Blue, 0...1.
    public var blue: Double
    /// Opacity, 0...1.
    public var alpha: Double

    /// Creates a color; components are clamped to 0...1.
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    /// Parses `#RRGGBB` or `#RRGGBBAA` (the `#` is optional, case doesn't matter). `nil` otherwise.
    public init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") {
            digits.removeFirst()
        }
        guard digits.count == 6 || digits.count == 8,
              digits.allSatisfy(\.isHexDigit),
              let value = UInt64(digits, radix: 16)
        else { return nil }
        let hasAlpha = digits.count == 8
        let rgb = hasAlpha ? value >> 8 : value
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            alpha: hasAlpha ? Double(value & 0xFF) / 255 : 1
        )
    }

    /// `#RRGGBB`, or `#RRGGBBAA` when the color is not opaque.
    public var hex: String {
        let parts = [red, green, blue].map { String(format: "%02X", Self.byte($0)) }.joined()
        return alpha < 1 ? "#\(parts)\(String(format: "%02X", Self.byte(alpha)))" : "#\(parts)"
    }

    /// Relative luminance as defined by WCAG 2 (0 = black, 1 = white).
    public var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// This color drawn over an opaque `background`: what the eye actually sees.
    public func composited(over background: RGBAColor) -> RGBAColor {
        func mix(_ top: Double, _ bottom: Double) -> Double {
            top * alpha + bottom * (1 - alpha)
        }
        return RGBAColor(
            red: mix(red, background.red),
            green: mix(green, background.green),
            blue: mix(blue, background.blue)
        )
    }

    /// WCAG contrast ratio between the two colors (1...21). Translucent colors are composited over
    /// the other one first; the background itself is treated as opaque.
    public static func contrastRatio(_ foreground: RGBAColor, _ background: RGBAColor) -> Double {
        let opaqueBackground = RGBAColor(red: background.red, green: background.green, blue: background.blue)
        let lumA = foreground.composited(over: opaqueBackground).relativeLuminance
        let lumB = opaqueBackground.relativeLuminance
        return (max(lumA, lumB) + 0.05) / (min(lumA, lumB) + 0.05)
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func byte(_ value: Double) -> Int {
        Int((value * 255).rounded())
    }
}

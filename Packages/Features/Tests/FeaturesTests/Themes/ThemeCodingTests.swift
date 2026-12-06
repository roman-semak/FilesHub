import Foundation
import Testing
@testable import Features

/// Theme files: colors, defaults for missing keys, round trips and readable errors.
struct ThemeCodingTests {
    private func decode(_ json: String) throws -> Theme {
        try JSONDecoder().decode(Theme.self, from: Data(json.utf8))
    }

    @Test func hexColorsParseAndFormat() throws {
        let color = try #require(RGBAColor(hex: "#ff8000"))
        #expect(color.red == 1)
        #expect(abs(color.green - 128.0 / 255) < 0.0001)
        #expect(color.blue == 0)
        #expect(color.alpha == 1)
        #expect(color.hex == "#FF8000")
        #expect(RGBAColor(hex: "11223380")?.hex == "#11223380")
        for bad in ["", "#123", "#GG0000", "#1234567", "red"] {
            #expect(RGBAColor(hex: bad) == nil, "\(bad)")
        }
        #expect(ThemeColor(string: "System") == .system)
    }

    @Test func roundTripKeepsEveryValue() throws {
        var colors = ThemeColors.system
        colors[.text] = .custom(RGBAColor(red: 0.9, green: 0.9, blue: 0.9))
        colors[.selection] = .custom(RGBAColor(red: 0.2, green: 0.3, blue: 0.5, alpha: 0.5))
        colors[.gitAdded] = .custom(RGBAColor(red: 0, green: 1, blue: 0))
        let theme = Theme(
            id: "Midnight", name: "Midnight", appearance: .dark, colors: colors,
            font: ThemeFont(name: "Menlo", size: 12), density: .compact
        )
        let data = try JSONEncoder().encode(theme)
        var decoded = try JSONDecoder().decode(Theme.self, from: data)
        #expect(decoded.id.isEmpty, "the id comes from the file name, not the file")
        decoded.id = theme.id
        // Colors go through 8-bit hex, so compare what a second round trip produces.
        let again = try JSONDecoder().decode(Theme.self, from: JSONEncoder().encode(decoded))
        #expect(again.colors == decoded.colors)
        #expect(decoded.name == "Midnight")
        #expect(decoded.appearance == .dark)
        #expect(decoded.font == ThemeFont(name: "Menlo", size: 12))
        #expect(decoded.density == .compact)
        #expect(decoded.colors[.text].custom?.hex == "#E6E6E6")
        #expect(decoded.colors[.selection].custom?.hex == "#334D8080")
        #expect(decoded.colors[.background] == .system)
    }

    @Test func missingKeysComeFromTheBaseTheme() throws {
        let empty = try decode("{}")
        #expect(empty.appearance == .system)
        #expect(empty.colors == Theme.followSystem.colors)
        #expect(empty.font == .system)
        #expect(empty.density == .regular)

        let partial = try decode(##"{"base": "dark", "colors": {"text": "#FFFFFF"}, "font": {"size": 15}}"##)
        #expect(partial.appearance == .dark)
        #expect(partial.colors[.text] == .custom(RGBAColor(red: 1, green: 1, blue: 1)))
        for role in ThemeColorRole.allCases where role != .text {
            #expect(partial.colors[role] == Theme.dark.colors[role])
        }
        #expect(partial.font.name == nil)
        #expect(partial.font.size == 15)
        #expect(partial.density == Theme.dark.density)
    }

    @Test func unknownKeysAreIgnoredAndSizesClamped() throws {
        let theme = try decode(##"{"colors": {"sparkle": "#FFFFFF"}, "font": {"size": 200}, "future": 1}"##)
        #expect(theme.colors.isAllSystem)
        #expect(theme.font.size == ThemeFont.sizeRange.upperBound)
    }

    @Test func badValuesThrowWithTheirLocation() {
        let cases = [
            (#"{"colors": {"text": "blue"}}"#, "colors.text"),
            (#"{"density": "huge"}"#, "density"),
            (#"{"font": {"size": "big"}}"#, "font.size"),
            ("not json", ""),
        ]
        for (json, location) in cases {
            do {
                _ = try decode(json)
                Issue.record("\(json) should not decode")
            } catch let error as DecodingError {
                let detail = ThemeDecodingDetail.describe(error)
                #expect(detail.hasPrefix(location), "\(detail)")
                #expect(!detail.isEmpty)
            } catch {
                Issue.record("unexpected \(error)")
            }
        }
    }

    @Test func rowHeightsFollowDensityAndFont() {
        #expect(RowDensity.regular.rowHeight(lineHeight: 16) == 20)
        #expect(RowDensity.compact.rowHeight(lineHeight: 16) == 17)
        #expect(RowDensity.comfortable.rowHeight(lineHeight: 16) == 24)
        #expect(RowDensity.compact.rowHeight(lineHeight: 10) == 16, "never below the icon size")
    }

    @Test func uniqueIDsAreFileSafe() {
        #expect(ThemeDirectory.uniqueID(for: "Mid/night", taken: []) == "Mid-night")
        #expect(ThemeDirectory.uniqueID(for: "..hidden", taken: []) == "hidden")
        #expect(ThemeDirectory.uniqueID(for: "", taken: []) == "Theme")
        #expect(ThemeDirectory.uniqueID(for: "builtin.dark", taken: []) == "Theme")
        #expect(ThemeDirectory.uniqueID(for: "Dark", taken: ["dark", "Dark 2"]) == "Dark 3")
    }
}

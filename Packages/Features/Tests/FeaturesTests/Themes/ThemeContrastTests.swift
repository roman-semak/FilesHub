import Testing
@testable import Features

/// Unreadable user colors fall back to system colors.
struct ThemeContrastTests {
    private let white = RGBAColor(red: 1, green: 1, blue: 1)
    private let black = RGBAColor(red: 0, green: 0, blue: 0)
    private let paleGray = RGBAColor(red: 0.85, green: 0.85, blue: 0.85)
    private let midGray = RGBAColor(red: 0.55, green: 0.55, blue: 0.55)

    /// System colors resolve like a light appearance: black text, white backgrounds, white text
    /// on an accent-blue selection.
    private func resolve(_ role: ThemeColorRole, _ color: ThemeColor) -> RGBAColor? {
        if let custom = color.custom {
            return custom
        }
        switch role {
        case .selection, .cursorRow: return RGBAColor(red: 0, green: 0.35, blue: 0.8)
        case .markedText: return white
        default: return role.isForeground ? black : white
        }
    }

    private func theme(_ colors: [ThemeColorRole: ThemeColor]) -> Theme {
        Theme(id: "t", name: "t", colors: ThemeColors(colors))
    }

    @Test func ratioMatchesWCAG() {
        #expect(abs(RGBAColor.contrastRatio(black, white) - 21) < 0.01)
        #expect(abs(RGBAColor.contrastRatio(white, white) - 1) < 0.0001)
        let translucentBlack = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)
        #expect(abs(RGBAColor.contrastRatio(translucentBlack, white) - 1) < 0.0001, "fully transparent = invisible")
    }

    @Test func nearlyInvisibleTextAlwaysFallsBack() {
        let input = theme([.text: .custom(paleGray), .secondaryText: .custom(midGray)])
        let adjusted = ThemeContrast.adjusted(input, increaseContrast: false, resolve: resolve)
        #expect(adjusted.colors[.text] == .system, "pale gray on white is ~1.4:1")
        #expect(adjusted.colors[.secondaryText] == .custom(midGray), "~2.7:1 is fine by default")
    }

    @Test func increaseContrastRequiresAA() {
        let input = theme([.secondaryText: .custom(midGray), .gitAdded: .custom(black)])
        let adjusted = ThemeContrast.adjusted(input, increaseContrast: true, resolve: resolve)
        #expect(adjusted.colors[.secondaryText] == .system)
        #expect(adjusted.colors[.gitAdded] == .custom(black))
    }

    @Test func markedTextIsCheckedAgainstTheSelection() {
        let input = theme([
            .selection: .custom(black),
            .markedText: .custom(RGBAColor(red: 0.1, green: 0.1, blue: 0.1)),
        ])
        let adjusted = ThemeContrast.adjusted(input, increaseContrast: false, resolve: resolve)
        #expect(adjusted.colors[.markedText] == .system)
        #expect(adjusted.colors[.selection] == .custom(black), "system white text reads fine on it")
    }

    @Test func customBackgroundFallsBackWhenSystemTextCannotBeRead() {
        let input = theme([.background: .custom(black), .rowStripe: .custom(black), .text: .custom(black)])
        let adjusted = ThemeContrast.adjusted(input, increaseContrast: false, resolve: resolve)
        #expect(adjusted.colors[.text] == .system)
        #expect(adjusted.colors[.background] == .system)
        #expect(adjusted.colors[.rowStripe] == .system)
    }

    @Test func readableThemesAndSystemColorsAreUntouched() {
        let readable = theme([.background: .custom(black), .text: .custom(white)])
        #expect(ThemeContrast.adjusted(readable, increaseContrast: true, resolve: resolve) == readable)
        #expect(ThemeContrast.adjusted(.dark, increaseContrast: true, resolve: resolve) == .dark)
    }
}

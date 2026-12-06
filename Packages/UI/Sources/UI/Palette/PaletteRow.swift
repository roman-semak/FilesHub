import AppKit
import SwiftUI

/// One row of the palette or Quick Open: icon, highlighted title, subtitle, and a shortcut on the right.
struct PaletteRow: View {
    let symbol: String
    let title: String
    let titleHighlights: [Range<Int>]
    let subtitle: String?
    var subtitleHighlights: [Range<Int>] = []
    let trailing: String?
    let isEnabled: Bool
    let isSelected: Bool
    let accessibilityText: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.highlighted(title, titleHighlights))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle, !subtitle.isEmpty {
                    Text(Self.highlighted(subtitle, subtitleHighlights))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
        )
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// `text` with the matched characters (offsets in `Character`s) in bold accent color.
    static func highlighted(_ text: String, _ ranges: [Range<Int>]) -> AttributedString {
        var result = AttributedString()
        var offset = 0
        let characters = Array(text)
        for range in ranges where range.lowerBound >= offset && range.upperBound <= characters.count {
            result += AttributedString(String(characters[offset ..< range.lowerBound]))
            var match = AttributedString(String(characters[range]))
            match.inlinePresentationIntent = .stronglyEmphasized
            match.foregroundColor = .accentColor
            result += match
            offset = range.upperBound
        }
        result += AttributedString(String(characters[offset...]))
        return result
    }

    /// Reads the newly highlighted row with VoiceOver: keyboard focus stays in the search field,
    /// so moving through rows with ↑/↓ wouldn't be announced otherwise.
    static func announce(_ text: String) {
        guard let window = NSApp.keyWindow else { return }
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }
}

/// The scrolling list under the search field, keeping the highlighted row visible.
struct PaletteList<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    let selection: Int?
    let onClick: (Int) -> Void
    @ViewBuilder let content: (Row, Bool) -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        content(row, index == selection)
                            .id(row.id)
                            .onTapGesture { onClick(index) }
                    }
                }
                .padding(6)
            }
            .onChange(of: selection) { _, newValue in
                if let newValue, rows.indices.contains(newValue) {
                    proxy.scrollTo(rows[newValue].id)
                }
            }
        }
    }
}

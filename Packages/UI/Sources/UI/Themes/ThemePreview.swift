import Features
import SwiftUI

/// A few sample rows drawn with a theme, as a pane would: stripes, a hidden file, a marked row,
/// the cursor row and Git letters. Decorative for VoiceOver, which reads one summary instead.
struct ThemePreview: View {
    let theme: PaneTheme

    private struct Sample: Identifiable {
        let id: Int
        let name: String
        let symbol: String
        var git: ThemeColorRole?
        var isHidden = false
        var isMarked = false
        var isCursor = false
    }

    private let samples = [
        Sample(id: 0, name: "Documents", symbol: "folder.fill"),
        Sample(id: 1, name: "README.md", symbol: "doc.text", git: .gitModified),
        Sample(id: 2, name: ".gitignore", symbol: "doc", isHidden: true),
        Sample(id: 3, name: "photo.jpg", symbol: "photo", git: .gitAdded, isMarked: true),
        Sample(id: 4, name: "notes.txt", symbol: "doc.text", git: .gitUntracked, isMarked: true, isCursor: true),
        Sample(id: 5, name: "old.log", symbol: "doc", git: .gitDeleted),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(samples) { row($0) }
        }
        .background(theme.swiftUIColor(.background))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .environment(\.colorScheme, theme.colorScheme ?? colorScheme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Preview of the theme “\(theme.theme.name)”", bundle: .module))
    }

    @Environment(\.colorScheme) private var colorScheme

    private func row(_ sample: Sample) -> some View {
        let textRole: ThemeColorRole = sample.isMarked ? .markedText : sample.isHidden ? .hiddenText : .text
        return HStack(spacing: 6) {
            Image(systemName: sample.symbol).frame(width: 16)
            Text(sample.name).font(Font(theme.font)).foregroundStyle(theme.swiftUIColor(textRole))
            Spacer()
            Text(sample.git.map(letter) ?? "")
                .font(Font(theme.secondaryFont))
                .foregroundStyle(sample.git.map { theme.swiftUIColor(sample.isMarked ? .markedText : $0) } ?? .clear)
            Text(verbatim: "12 KB")
                .font(Font(theme.secondaryFont))
                .foregroundStyle(theme.swiftUIColor(sample.isMarked ? .markedText : .secondaryText))
        }
        .padding(.horizontal, 8)
        .frame(height: theme.rowHeight)
        .background(background(for: sample))
    }

    private func background(for sample: Sample) -> Color {
        if sample.isCursor {
            return theme.swiftUIColor(.cursorRow)
        }
        if sample.isMarked {
            return theme.swiftUIColor(.selection)
        }
        return sample.id % 2 == 1 ? theme.swiftUIColor(.rowStripe) : .clear
    }

    private func letter(_ role: ThemeColorRole) -> String {
        switch role {
        case .gitModified: "M"
        case .gitAdded: "A"
        case .gitDeleted: "D"
        default: "?"
        }
    }
}

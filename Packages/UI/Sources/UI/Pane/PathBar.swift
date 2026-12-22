import Core
import SwiftUI

/// Clickable breadcrumb of the pane's folder. Clicking a segment opens that folder and puts the
/// cursor on the child we came from, like Backspace does.
struct PathBar: View {
    let path: VFSPath
    /// Shown for the root folder of a remote location (e.g. `sftp://roman@host`) instead of "/".
    var locationName: String?
    /// The pane browses an archive: the root shows as the archive's name with a box icon,
    /// so the bar reads `archive.zip › inner › path`.
    var isArchive = false
    /// The pane lists search results: the root shows as the search's title with a magnifier icon.
    var isResults = false
    let isActive: Bool
    /// Leaves the archive: the button at the left of the bar, shown while `isArchive`.
    var onExitArchive: (@MainActor () -> Void)?
    /// Text color, highlight and light/dark appearance follow the panes' theme.
    var theme = PaneTheme.standard
    let onNavigate: @MainActor (_ folder: VFSPath, _ selecting: VFSPath?) -> Void

    var body: some View {
        // Fits → left-aligned row; too deep → horizontal scroll that starts at the current folder.
        HStack(spacing: 4) {
            if isArchive, let onExitArchive {
                exitButton(onExitArchive)
            }
            ViewThatFits(in: .horizontal) {
                segments.frame(maxWidth: .infinity, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) { segments }
                    .defaultScrollAnchor(.trailing)
            }
        }
        .font(.callout.weight(isActive ? .semibold : .regular))
        .foregroundStyle(theme.swiftUIColor(isActive ? .text : .secondaryText))
        .padding(.vertical, 3)
        .background {
            // `ZStack` layers the theme's background (if it has one) under the active highlight.
            ZStack {
                if hasOwnBackground {
                    theme.swiftUIColor(.background)
                }
                if isActive {
                    highlight
                }
            }
        }
        // A forced light/dark theme applies to the bar too; otherwise the window's own scheme.
        .environment(\.colorScheme, theme.colorScheme ?? colorScheme)
        .accessibilityElement(children: .contain)
        // Inside an archive the archive's name leads, as on screen: "archive.zip/inner/path".
        .accessibilityLabel(String(
            localized: "Current folder: \(isArchive || isResults ? (locationName ?? "") + path.string : path.string)",
            bundle: .module
        ))
    }

    @Environment(\.colorScheme) private var colorScheme

    /// The bar paints its own background when the theme sets one or forces light/dark;
    /// otherwise it stays transparent over the window, as before themes.
    private var hasOwnBackground: Bool {
        theme.theme.appearance != .system || theme.theme.colors[.background] != .system
    }

    private var highlight: Color {
        theme.theme.colors[.selection] == .system
            ? Color.accentColor.opacity(0.12)
            : theme.swiftUIColor(.selection).opacity(0.25)
    }

    private var segments: some View {
        let lineage = path.lineage
        return HStack(spacing: 2) {
            ForEach(Array(lineage.enumerated()), id: \.offset) { index, folder in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                if lineage.indices.contains(index + 1) {
                    segment(folder, child: lineage[index + 1])
                } else {
                    label(folder) // the current folder: nothing to navigate to
                }
            }
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }

    private func label(_ folder: VFSPath) -> some View {
        HStack(spacing: 3) {
            if folder.isRoot, isArchive || isResults {
                Image(systemName: isResults ? "magnifyingglass" : "archivebox").accessibilityHidden(true)
            }
            Text(rootOrName(folder))
        }
        .lineLimit(1)
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
    }

    /// The way out of an archive, where the eye already is: next to the archive's name.
    private func exitButton(_ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Label(String(localized: "Exit Archive", bundle: .module), systemImage: "arrow.uturn.backward")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.leading, 6)
        .help(String(localized: "Back to the folder with \(locationName ?? "")", bundle: .module))
    }

    private func rootOrName(_ folder: VFSPath) -> String {
        guard folder.isRoot else { return folder.name }
        guard let locationName else { return "/" }
        return isArchive || isResults ? locationName : "\(locationName)/"
    }

    private func segment(_ folder: VFSPath, child: VFSPath) -> some View {
        Button {
            onNavigate(folder, child)
        } label: {
            label(folder).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(folder.string)
        .accessibilityLabel(folder.isRoot ? locationName ?? String(localized: "Root folder", bundle: .module) : folder
            .name)
    }
}

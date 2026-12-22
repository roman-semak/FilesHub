import Core
import SwiftUI

/// The ".." row above an archive's list: one click goes up a level, and from the archive's root it leaves the
/// archive. It is a fixed row, not a table row, so selection, drag and drop and Quick Look never see it.
struct ParentFolderRow: View {
    let archiveName: String
    let path: VFSPath
    var theme = PaneTheme.standard
    let action: @MainActor () -> Void

    @State private var isHovering = false

    /// "Exit archive.zip" at the root, otherwise ".. (parent)", where the parent of a top-level folder is the archive.
    static func title(archiveName: String, path: VFSPath) -> String {
        guard let parent = path.parent else {
            return String(localized: "Exit \(archiveName)", bundle: .module)
        }
        return ".. (\(parent.isRoot ? archiveName : parent.name))"
    }

    var body: some View {
        let title = Self.title(archiveName: archiveName, path: path)
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: path.isRoot ? "arrow.uturn.backward" : "arrow.turn.left.up")
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(isHovering ? Color.accentColor.opacity(0.12) : .clear)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.swiftUIColor(.text))
        .onHover { isHovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

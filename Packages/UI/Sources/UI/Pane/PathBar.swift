import Core
import SwiftUI

/// Clickable breadcrumb of the pane's folder. Clicking a segment opens that folder and puts the
/// cursor on the child we came from, like Backspace does.
struct PathBar: View {
    let path: VFSPath
    let isActive: Bool
    let onNavigate: @MainActor (_ folder: VFSPath, _ selecting: VFSPath?) -> Void

    var body: some View {
        let lineage = path.lineage
        // Horizontal scrolling keeps deep paths usable; the default anchor shows the current folder.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(lineage.enumerated()), id: \.offset) { index, folder in
                    if index > 0 {
                        Image(systemName: "chevron.compact.right")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    segment(folder, child: lineage.indices.contains(index + 1) ? lineage[index + 1] : nil)
                }
            }
            .padding(.horizontal, 6)
        }
        .defaultScrollAnchor(.trailing)
        .font(.callout.weight(isActive ? .semibold : .regular))
        .foregroundStyle(isActive ? .primary : .secondary)
        .padding(.vertical, 3)
        .background(isActive ? Color.accentColor.opacity(0.12) : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Current folder: \(path.string)", bundle: .module))
    }

    private func segment(_ folder: VFSPath, child: VFSPath?) -> some View {
        Button {
            onNavigate(folder, child)
        } label: {
            Text(folder.isRoot ? "/" : folder.name)
                .lineLimit(1)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(child == nil)
        .help(folder.string)
        .accessibilityLabel(folder.isRoot ? String(localized: "Root folder", bundle: .module) : folder.name)
    }
}

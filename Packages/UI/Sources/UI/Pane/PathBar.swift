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
    let isActive: Bool
    let onNavigate: @MainActor (_ folder: VFSPath, _ selecting: VFSPath?) -> Void

    var body: some View {
        // Fits → left-aligned row; too deep → horizontal scroll that starts at the current folder.
        ViewThatFits(in: .horizontal) {
            segments.frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) { segments }
                .defaultScrollAnchor(.trailing)
        }
        .font(.callout.weight(isActive ? .semibold : .regular))
        .foregroundStyle(isActive ? .primary : .secondary)
        .padding(.vertical, 3)
        .background(isActive ? Color.accentColor.opacity(0.12) : Color.clear)
        .accessibilityElement(children: .contain)
        // Inside an archive the archive's name leads, as on screen: "archive.zip/inner/path".
        .accessibilityLabel(String(
            localized: "Current folder: \(isArchive ? (locationName ?? "") + path.string : path.string)",
            bundle: .module
        ))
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
            if isArchive, folder.isRoot {
                Image(systemName: "archivebox").accessibilityHidden(true)
            }
            Text(rootOrName(folder))
        }
        .lineLimit(1)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
    }

    private func rootOrName(_ folder: VFSPath) -> String {
        guard folder.isRoot else { return folder.name }
        guard let locationName else { return "/" }
        return isArchive ? locationName : "\(locationName)/"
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

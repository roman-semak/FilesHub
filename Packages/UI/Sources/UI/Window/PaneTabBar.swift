import SwiftUI

/// Tab strip above a pane. Hidden while there's only one tab, like Finder.
struct PaneTabBar: View {
    let tabs: PaneTabs
    let onActivate: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                tabButton(tab, index: index)
            }
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func tabButton(_ tab: PaneViewModel, index: Int) -> some View {
        let isSelected = index == tabs.selectedIndex
        let title = tab.path.isRoot ? "/" : tab.path.name
        return HStack(spacing: 4) {
            Button {
                tabs.close(at: index)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(String(localized: "Close Tab \(title)", bundle: .module))
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: 200)
        .background(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            onActivate()
            tabs.select(index)
        }
        .help(tab.path.string)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

extension PaneViewModel: Identifiable {}

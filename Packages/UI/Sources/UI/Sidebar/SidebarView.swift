import Core
import SwiftUI

/// The window sidebar. A SwiftUI `List` is fine here: it holds a few dozen rows, not a folder listing.
struct SidebarView: View {
    let sidebar: SidebarModel
    /// The active pane's folder, highlighted when it matches an item.
    let currentPath: VFSPath
    let onOpen: @MainActor (VFSPath) -> Void

    var body: some View {
        List {
            section(String(localized: "Favorites", bundle: .module), sidebar.favorites)
            section(String(localized: "Locations", bundle: .module), sidebar.volumes)
            if !sidebar.recents.isEmpty {
                section(
                    String(localized: "Recent", bundle: .module),
                    sidebar.recents.map {
                        SidebarItem(path: $0, title: $0.isRoot ? "/" : $0.name, systemImage: "clock")
                    }
                )
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [SidebarItem]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: SidebarItem) -> some View {
        Button {
            onOpen(item.path)
        } label: {
            Label(item.title, systemImage: item.systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(item.path == currentPath ? .semibold : .regular)
        .help(item.path.string)
    }
}

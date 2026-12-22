import Connections
import Core
import Features
import Mount
import Plugins
import SwiftUI

/// The window sidebar. A SwiftUI `List` is fine here: it holds a few dozen rows, not a folder listing.
struct SidebarView: View {
    let sidebar: SidebarModel
    /// The active pane's folder, highlighted when it matches an item.
    let currentPath: VFSPath
    let onOpen: @MainActor (VFSPath) -> Void
    /// Saved servers, if the app supports them.
    var servers: ServersModel?
    /// The server shown in the active pane, highlighted.
    var activeServer: ConnectionProfile.ID?
    var onServer: @MainActor (ServerAction) -> Void = { _ in }
    /// Folders mounted in Finder, if the app supports mounting.
    var mounts: MountsModel?
    var onMount: @MainActor (MountAction) -> Void = { _ in }
    /// File systems of enabled provider plugins (ADR 0019).
    var pluginLocations: [PluginManager.Location] = []
    /// The plugin location shown in the active pane, highlighted.
    var activePluginLocation: String?
    var onPluginLocation: @MainActor (PluginManager.Location) -> Void = { _ in }
    /// The active keymap, for the shortcuts block at the bottom.
    var keymap = Keymap.standard
    /// Whether the shortcuts block is open; closed until the user opens it, then remembered.
    @AppStorage("sidebar.shortcutsExpanded") private var shortcutsExpanded = false

    /// What the user did with a server row.
    enum ServerAction {
        case connect(ConnectionProfile), edit(ConnectionProfile), disconnect(ConnectionProfile), add
    }

    /// What the user did with a mounted volume's row.
    enum MountAction {
        case reveal(MountedVolume), unmount(MountedVolume)
    }

    var body: some View {
        List {
            section(String(localized: "Favorites", bundle: .module), sidebar.allFavorites)
            section(String(localized: "Locations", bundle: .module), sidebar.volumes)
            if let servers {
                serversSection(servers)
            }
            if !pluginLocations.isEmpty {
                pluginLocationsSection
            }
            if let mounts, !mounts.volumes.isEmpty {
                mountsSection(mounts.volumes)
            }
            if !sidebar.recents.isEmpty {
                section(
                    String(localized: "Recent", bundle: .module),
                    sidebar.recents.map {
                        SidebarItem(path: $0, title: $0.isRoot ? "/" : $0.name, systemImage: "clock")
                    }
                )
            }
            shortcutsSection
        }
        .listStyle(.sidebar)
        // Dropping a folder (from a pane or from Finder) anywhere on the sidebar pins it.
        .dropDestination(for: URL.self) { urls, _ in
            let folders = PinnedFolders.folders(in: urls)
            sidebar.pin(folders)
            return !folders.isEmpty
        }
    }

    /// The most used commands with their keys, folded away at the bottom of the list.
    private var shortcutsSection: some View {
        Section(String(localized: "Keyboard Shortcuts", bundle: .module), isExpanded: $shortcutsExpanded) {
            ForEach(SidebarShortcuts.rows(for: keymap)) { row in
                HStack {
                    Text(row.title)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(row.keys)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func serversSection(_ servers: ServersModel) -> some View {
        Section(String(localized: "Servers", bundle: .module)) {
            ForEach(servers.profiles) { profile in
                Button {
                    onServer(.connect(profile))
                } label: {
                    HStack {
                        Label(profile.name, systemImage: profile.kind.systemImage)
                        Spacer()
                        if servers.connecting.contains(profile.id) {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The icon tells the service apart; VoiceOver hears it as text instead.
                .accessibilityLabel(Self.accessibilityLabel(profile, configured: servers.isConfigured(profile.kind)))
                .fontWeight(profile.id == activeServer ? .semibold : .regular)
                .help(profile.displayAddress)
                .contextMenu {
                    Button(String(localized: "Connect", bundle: .module)) { onServer(.connect(profile)) }
                    Button(String(localized: "Edit…", bundle: .module)) { onServer(.edit(profile)) }
                    Button(String(localized: "Disconnect", bundle: .module)) { onServer(.disconnect(profile)) }
                }
            }
            Button {
                onServer(.add)
            } label: {
                Label(String(localized: "Add Server…", bundle: .module), systemImage: "plus")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    /// File systems provided by plugins: a click opens one in the active pane.
    private var pluginLocationsSection: some View {
        Section(String(localized: "Plugins", bundle: .module)) {
            ForEach(pluginLocations) { location in
                pluginLocationRow(location)
            }
        }
    }

    private func pluginLocationRow(_ location: PluginManager.Location) -> some View {
        Button {
            onPluginLocation(location)
        } label: {
            Label(location.title, systemImage: "puzzlepiece.extension")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(location.id == activePluginLocation ? .semibold : .regular)
        .accessibilityLabel(String(localized: "\(location.title), provided by \(location.pluginName)", bundle: .module))
        .help(location.pluginName)
    }

    /// Volumes served by DualPane: a click shows the disk in Finder, the menu unmounts it.
    private func mountsSection(_ volumes: [MountedVolume]) -> some View {
        Section(String(localized: "Mounted in Finder", bundle: .module)) {
            ForEach(volumes) { volume in
                Button {
                    onMount(.reveal(volume))
                } label: {
                    Label(volume.name, systemImage: "externaldrive.connected.to.line.below")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "\(volume.name), mounted in Finder", bundle: .module))
                .help(volume.mountPoint.path)
                .contextMenu {
                    Button(String(localized: "Show in Finder", bundle: .module)) { onMount(.reveal(volume)) }
                    Button(String(localized: "Unmount", bundle: .module)) { onMount(.unmount(volume)) }
                }
            }
        }
    }

    /// "Name, Dropbox", plus a note when this build can't connect to the service.
    static func accessibilityLabel(_ profile: ConnectionProfile, configured: Bool) -> String {
        let label = "\(profile.name), \(profile.kind.displayName)"
        guard !configured else { return label }
        return label + ", " + String(localized: "not available in this version", bundle: .module)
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
        .contextMenu {
            // Only folders the user pinned can go; Home, Downloads and the other standard places stay.
            if sidebar.isPinned(item.path) {
                Button(String(localized: "Remove from Favorites", bundle: .module)) { sidebar.unpin(item.path) }
            }
        }
    }
}

import Core
import SwiftUI

/// The window content: two panes side by side. Tab moves keyboard focus between them.
public struct DualPaneView: View {
    private let model: DualPaneViewModel
    /// The app's keymap, if the app provides one (previews and tests don't). The optional form of
    /// `@Environment(Type.self)` returns `nil` instead of crashing when nothing was injected.
    @Environment(KeymapStore.self) private var keymapStore: KeymapStore?

    /// Creates the view. Call order doesn't matter: both panes start loading when it appears.
    public init(model: DualPaneViewModel) {
        self.model = model
    }

    public var body: some View {
        // NavigationSplitView gives the standard collapsible sidebar with its toolbar toggle and ⌃⌘S.
        NavigationSplitView {
            SidebarView(
                sidebar: model.sidebar,
                // Local places aren't highlighted while the active pane shows a server.
                currentPath: sidebarPath,
                onOpen: model.open,
                servers: model.servers,
                activeServer: model.activeServer?.id,
                onServer: model.handle,
                mounts: model.mounts,
                onMount: model.handle,
                pluginLocations: model.plugins?.locations ?? [],
                activePluginLocation: model.activePluginLocation?.id,
                onPluginLocation: model.openPluginLocation,
                keymap: model.keymap
            )
            .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 300)
        } detail: {
            HSplitView {
                pane(.left, title: String(localized: "Left pane", bundle: .module))
                pane(.right, title: String(localized: "Right pane", bundle: .module))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                ToolbarButtons(items: ToolbarCommands.navigation, model: model)
            }
            ToolbarItemGroup(placement: .secondaryAction) {
                ToolbarButtons(items: ToolbarCommands.files, model: model)
            }
            ToolbarItem(placement: .primaryAction) {
                if let remoteEdits = model.remoteEdits, !remoteEdits.sessions.isEmpty {
                    RemoteEditsToolbarButton(model: remoteEdits)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                OperationsToolbarButton(center: model.operations)
            }
        }
        // Split into modifiers: one long chain is too slow to type-check for older compilers.
        .modifier(DualPaneSheets(model: model))
        .modifier(DualPaneAlerts(model: model))
        // Lets the menu bar (DualPaneCommands) reach the model of the focused window.
        .focusedSceneValue(\.dualPane, model)
        .onAppear { model.start() }
        // Each window keeps a copy of the active keymap; `initial: true` also copies it on appear.
        .onChange(of: keymapStore?.keymap, initial: true) { _, keymap in
            if let keymap {
                model.keymap = keymap
            }
        }
    }

    /// The folder local places are highlighted for: none while the active pane shows a server or
    /// a plugin's file system.
    private var sidebarPath: VFSPath {
        if model.activeServer != nil || model.activePluginLocation != nil {
            return .root
        }
        return model.activePane.path
    }

    private func pane(_ side: DualPaneViewModel.Side, title: String) -> some View {
        let tabs = model.tabs(side)
        let shown = tabs.selected
        return VStack(spacing: 0) {
            if tabs.tabs.count > 1 {
                PaneTabBar(tabs: tabs, onActivate: { model.activate(side) })
                Divider()
            }
            PaneView(
                model: tabs.selected,
                isActive: model.activeSide == side,
                title: title,
                onCommand: { model.perform($0, from: side) },
                keymap: model.keymap,
                onActivate: { model.activate(side) },
                contextMenu: { model.contextMenuEntries(onItem: $0) },
                onDrop: { content, folder, decision in
                    model.drop(content, into: folder, on: side, isMove: decision == .move)
                },
                onRename: { model.commitRename($0, to: $1, in: shown) }
            )
            // A fresh table per tab: each tab has its own snapshot versions and selection requests.
            .id(ObjectIdentifier(tabs.selected))
        }
        .frame(minWidth: 300)
    }
}

/// Focused-value key for the window's ``DualPaneViewModel``.
struct DualPaneFocusedKey: FocusedValueKey {
    typealias Value = DualPaneViewModel
}

public extension FocusedValues {
    /// The ``DualPaneViewModel`` of the key window, used by menu commands.
    var dualPane: DualPaneViewModel? {
        get { self[DualPaneFocusedKey.self] }
        set { self[DualPaneFocusedKey.self] = newValue }
    }
}

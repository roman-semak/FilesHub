import SwiftUI

/// The window content: two panes side by side. Tab moves keyboard focus between them.
public struct DualPaneView: View {
    private let model: DualPaneViewModel
    @Environment(\.controlActiveState) private var controlActiveState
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
                currentPath: model.activeServer == nil ? model.activePane.path : .root,
                onOpen: model.open,
                servers: model.servers,
                activeServer: model.activeServer?.id,
                onServer: model.handle,
                mounts: model.mounts,
                onMount: model.handle
            )
            .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 300)
        } detail: {
            HSplitView {
                pane(.left, title: String(localized: "Left pane", bundle: .module))
                pane(.right, title: String(localized: "Right pane", bundle: .module))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let remoteEdits = model.remoteEdits, !remoteEdits.sessions.isEmpty {
                    RemoteEditsToolbarButton(model: remoteEdits)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                OperationsToolbarButton(center: model.operations)
            }
        }
        .operationsSheets(model.operations)
        .sheet(item: Binding(get: { model.prompt }, set: {
            if $0 == nil {
                model.dismissPrompt()
            }
        })) { prompt in
            OperationPromptSheet(prompt: prompt, model: model)
                // A new draft (e.g. one with an error) keeps the typed text: same id, same view.
                .id(prompt.id)
        }
        .sheet(item: Binding(get: { model.compareSession }, set: {
            if $0 == nil {
                model.closeCompare()
            }
        })) { session in
            CompareSheet(model: session, onClose: model.closeCompare)
        }
        .sheet(isPresented: Binding(get: { model.isSearchShown }, set: {
            if !$0 {
                model.closeSearch()
            }
        })) {
            if let search = model.searchModel {
                SearchSheet(
                    model: search, onReveal: model.reveal, onShowResults: model.showSearchResultsInPane,
                    onClose: model.closeSearch
                )
            }
        }
        .sheet(item: Binding(get: { model.batchRename }, set: {
            if $0 == nil {
                model.dismissBatchRename()
            }
        })) { batch in
            BatchRenameSheet(model: batch, window: model)
        }
        .uninstallerSheets(model)
        .sheet(item: Binding(get: { model.serverSheet }, set: { model.serverSheet = $0 })) { sheet in
            if let servers = model.servers {
                ServersSheet(window: model, servers: servers, mode: sheet, startedInList: sheet == .list)
            }
        }
        .commandPalette(model)
        // Only the key window shows connection questions, and not while a servers sheet is up
        // (that sheet shows them itself).
        .authPrompts(model.authPrompts, isEnabled: controlActiveState == .key && model.serverSheet == nil)
        .remoteEditAlerts(model.remoteEdits, isEnabled: controlActiveState == .key)
        .alert(
            String(localized: "Can’t connect to “\(model.connectionError?.serverName ?? "")”", bundle: .module),
            isPresented: Binding(
                get: { model.connectionError != nil },
                set: {
                    if !$0 {
                        model.connectionError = nil
                    }
                }
            ),
            presenting: model.connectionError
        ) { _ in
            Button(String(localized: "OK", bundle: .module)) { model.connectionError = nil }
        } message: { failure in
            Text([failure.message, failure.detail].compactMap(\.self).joined(separator: "\n\n"))
        }
        .alert(
            String(localized: "Can’t open “\(model.archiveError?.serverName ?? "")” as an archive", bundle: .module),
            isPresented: Binding(
                get: { model.archiveError != nil },
                set: {
                    if !$0 {
                        model.dismissArchiveError()
                    }
                }
            ),
            presenting: model.archiveError
        ) { _ in
            Button(String(localized: "OK", bundle: .module)) { model.dismissArchiveError() }
        } message: { failure in
            Text(failure.message)
        }
        .pluginAlerts(model)
        .mountAlerts(model)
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

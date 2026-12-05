import SwiftUI

/// The window content: two panes side by side. Tab moves keyboard focus between them.
public struct DualPaneView: View {
    private let model: DualPaneViewModel

    /// Creates the view. Call order doesn't matter: both panes start loading when it appears.
    public init(model: DualPaneViewModel) {
        self.model = model
    }

    public var body: some View {
        // NavigationSplitView gives the standard collapsible sidebar with its toolbar toggle and ⌃⌘S.
        NavigationSplitView {
            SidebarView(sidebar: model.sidebar, currentPath: model.activePane.path, onOpen: model.open)
                .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 300)
        } detail: {
            HSplitView {
                pane(.left, title: String(localized: "Left pane", bundle: .module))
                pane(.right, title: String(localized: "Right pane", bundle: .module))
            }
        }
        .toolbar {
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
        // Lets the menu bar (DualPaneCommands) reach the model of the focused window.
        .focusedSceneValue(\.dualPane, model)
        .onAppear { model.start() }
    }

    private func pane(_ side: DualPaneViewModel.Side, title: String) -> some View {
        let tabs = model.tabs(side)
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
                onActivate: { model.activate(side) },
                onDrop: { content, folder, decision in
                    model.drop(content, into: folder, on: side, isMove: decision == .move)
                }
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

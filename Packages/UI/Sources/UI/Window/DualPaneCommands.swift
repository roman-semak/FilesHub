import SwiftUI

/// Menu bar items for pane navigation. They act on the active pane of the key window.
/// Menus make the shortcuts discoverable. The same commands also work through ``PaneKeymap``.
public struct DualPaneCommands: Commands {
    @FocusedValue(\.dualPane) private var model: DualPaneViewModel?

    /// Creates the commands.
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button(hiddenFilesTitle) { perform(.toggleHidden) }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button(String(localized: "Reload", bundle: .module)) { perform(.reload) }
                .keyboardShortcut("r")
                .disabled(model == nil)
            Button(String(localized: "Quick Look", bundle: .module)) { perform(.quickLook) }
                .keyboardShortcut("y")
                .disabled(model?.activePane.cursor == nil)
            Divider()
        }
        CommandMenu(String(localized: "Go", bundle: .module)) {
            Button(String(localized: "Back", bundle: .module)) { perform(.back) }
                .keyboardShortcut("[")
                .disabled(model?.activePane.history.canGoBack != true)
            Button(String(localized: "Forward", bundle: .module)) { perform(.forward) }
                .keyboardShortcut("]")
                .disabled(model?.activePane.history.canGoForward != true)
            Button(String(localized: "Enclosing Folder", bundle: .module)) { perform(.goUp) }
                .keyboardShortcut(.upArrow)
                .disabled(model?.activePane.path.isRoot != false)
            Button(String(localized: "Open", bundle: .module)) { perform(.open) }
                .keyboardShortcut(.downArrow)
                .disabled(model?.activePane.cursor == nil)
        }
    }

    private var hiddenFilesTitle: String {
        model?.activePane.showsHidden == true
            ? String(localized: "Hide Hidden Files", bundle: .module)
            : String(localized: "Show Hidden Files", bundle: .module)
    }

    private func perform(_ command: PaneCommand) {
        guard let model else { return }
        model.perform(command, from: model.activeSide)
    }
}

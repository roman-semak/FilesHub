import AppKit
import SwiftUI

/// Menu bar items for pane navigation. They act on the active pane of the key window.
/// Menus make the shortcuts discoverable. The same commands also work through ``PaneKeymap``.
public struct DualPaneCommands: Commands {
    @FocusedValue(\.dualPane) private var model: DualPaneViewModel?

    /// Creates the commands.
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(String(localized: "New Tab", bundle: .module)) { perform(.newTab) }
                .keyboardShortcut("t")
                .disabled(model == nil)
            Button(String(localized: "Close Tab", bundle: .module)) { perform(.closeTab) }
                .keyboardShortcut("w", modifiers: .control)
                .disabled(activeTabs.map { $0.tabs.count < 2 } ?? true)
            Button(String(localized: "Show Next Tab", bundle: .module)) { perform(.nextTab) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(activeTabs.map { $0.tabs.count < 2 } ?? true)
            Button(String(localized: "Show Previous Tab", bundle: .module)) { perform(.previousTab) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(activeTabs.map { $0.tabs.count < 2 } ?? true)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button(String(localized: "New Folder", bundle: .module)) { perform(.newFolder) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!isIdle)
            Button(String(localized: "New File", bundle: .module)) { perform(.newFile) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!isIdle)
            Divider()
            Button(String(localized: "Copy to Other Pane", bundle: .module)) { perform(.copyToOtherPane) }
                .keyboardShortcut(Self.functionKey(NSF5FunctionKey), modifiers: [])
                .disabled(!hasTargets)
            Button(String(localized: "Move to Other Pane", bundle: .module)) { perform(.moveToOtherPane) }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: [])
                .disabled(!hasTargets)
            Button(String(localized: "Rename…", bundle: .module)) { perform(.rename) }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: .shift)
                .disabled(!isIdle || model?.activePane.cursor == nil)
            Divider()
            Button(String(localized: "Move to Trash", bundle: .module)) { perform(.trash) }
                .keyboardShortcut(.delete)
                .disabled(!hasTargets)
            Button(String(localized: "Delete Immediately…", bundle: .module)) { perform(.deletePermanently) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .disabled(!hasTargets)
        }
        // ⌘C / ⌘V stay the system's Copy / Paste: the table answers them (PaneNSTableView), and text
        // fields in dialogs keep working.
        CommandGroup(after: .pasteboard) {
            Button(String(localized: "Move Item Here", bundle: .module)) { perform(.moveHere) }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!isIdle)
        }
        CommandGroup(after: .sidebar) {
            Button(hiddenFilesTitle) { perform(.toggleHidden) }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button(String(localized: "Reload", bundle: .module)) { perform(.reload) }
                .keyboardShortcut("r")
                .disabled(model == nil)
            Button(String(localized: "Calculate Folder Sizes", bundle: .module)) { perform(.calculateSizes) }
                .keyboardShortcut("s", modifiers: [.command, .option])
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
            Divider()
            ForEach(model?.sidebar.favorites ?? []) { item in
                Button(item.title) { model?.open(item.path) }
                    .keyboardShortcut(item.shortcut)
            }
        }
    }

    /// The window is showing panes, not a dialog (whose text field owns the keyboard).
    private var isIdle: Bool {
        model.map { $0.prompt == nil && $0.operations.questions.isEmpty } ?? false
    }

    private var hasTargets: Bool {
        isIdle && model.map { !$0.activePane.operationTargets.isEmpty } ?? false
    }

    /// A menu shortcut for an F-key. AppKit represents function keys as private-use characters.
    private static func functionKey(_ code: Int) -> KeyEquivalent {
        KeyEquivalent(UnicodeScalar(UInt16(code)).map(Character.init) ?? " ")
    }

    private var activeTabs: PaneTabs? {
        model.map { $0.tabs($0.activeSide) }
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

private extension View {
    /// `keyboardShortcut` for an optional shortcut.
    @ViewBuilder
    func keyboardShortcut(_ shortcut: SidebarItem.Shortcut?) -> some View {
        if let shortcut {
            keyboardShortcut(KeyEquivalent(shortcut.key), modifiers: shortcut.modifiers)
        } else {
            self
        }
    }
}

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
                .disabled(!isIdle || !supports(.newFolder))
            Button(String(localized: "New File", bundle: .module)) { perform(.newFile) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!isIdle || !supports(.newFile))
            // ⇧⌘K (⌘K is kept for the command palette, M6).
            Button(String(localized: "Connect to Server…", bundle: .module)) { model?.showConnectToServer() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(model?.servers == nil)
            // ⌘F here; ⌥F7 (Total Commander) is in the pane key map, since a menu item has one shortcut.
            Button(String(localized: "Find Files…", bundle: .module)) { perform(.search) }
                .keyboardShortcut("f")
                .disabled(!isIdle)
            Button(String(localized: "Open in Terminal", bundle: .module)) { perform(.openInTerminal) }
                .keyboardShortcut("t", modifiers: [.control, .option])
                .disabled(!isIdle || !supports(.openInTerminal))
            Divider()
            Button(String(localized: "View", bundle: .module)) { perform(.view) }
                .keyboardShortcut(Self.functionKey(NSF3FunctionKey), modifiers: [])
                .disabled(!isIdle || model?.activePane.cursorItem.map { $0.kind == .directory } ?? true)
            Button(String(localized: "Edit", bundle: .module)) { perform(.edit) }
                .keyboardShortcut(Self.functionKey(NSF4FunctionKey), modifiers: [])
                .disabled(!isIdle || model?.activePane.cursorItem.map { $0.kind == .directory } ?? true)
            Button(String(localized: "Edit in DualPane", bundle: .module)) { perform(.editBuiltIn) }
                .keyboardShortcut(Self.functionKey(NSF4FunctionKey), modifiers: .shift)
                .disabled(!isIdle || model?.activePane.cursorItem.map { $0.kind == .directory } ?? true)
            Button(String(localized: "Copy to Other Pane", bundle: .module)) { perform(.copyToOtherPane) }
                .keyboardShortcut(Self.functionKey(NSF5FunctionKey), modifiers: [])
                .disabled(!hasTargets || !supports(.copyToOtherPane))
            Button(String(localized: "Move to Other Pane", bundle: .module)) { perform(.moveToOtherPane) }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: [])
                .disabled(!hasTargets || !supports(.moveToOtherPane))
            Button(String(localized: "Rename…", bundle: .module)) { perform(.rename) }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: .shift)
                .disabled(!isIdle || model?.activePane.cursor == nil || !supports(.rename))
            // ⌃M like Total Commander: ⌘M is the system's Minimize.
            Button(String(localized: "Batch Rename…", bundle: .module)) { perform(.batchRename) }
                .keyboardShortcut("m", modifiers: .control)
                .disabled(!isIdle || model?.activePane.snapshot.rows.isEmpty != false || !supports(.batchRename))
            // ⌥F5 like Total Commander's "Pack".
            Button(String(localized: "Create Archive…", bundle: .module)) { perform(.createArchive) }
                .keyboardShortcut(Self.functionKey(NSF5FunctionKey), modifiers: .option)
                .disabled(!hasTargets || model?.archives == nil || !supports(.createArchive))
            Divider()
            Button(String(localized: "Move to Trash", bundle: .module)) { perform(.trash) }
                .keyboardShortcut(.delete)
                .disabled(!hasTargets || !supports(.trash))
            Button(String(localized: "Delete Immediately…", bundle: .module)) { perform(.deletePermanently) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .disabled(!hasTargets || !supports(.deletePermanently))
            Divider()
            Button(String(localized: "Uninstall App…", bundle: .module)) { perform(.uninstallApp) }
                .disabled(!isIdle)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(undoTitle) { undoOrRedo(isUndo: true) }
                .keyboardShortcut("z")
                .disabled(model != nil && isIdle && model?.history.undoTitle == nil)
            Button(redoTitle) { undoOrRedo(isUndo: false) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(model != nil && isIdle && model?.history.redoTitle == nil)
        }
        // ⌘C / ⌘V stay the system's Copy / Paste: the table answers them (PaneNSTableView), and text
        // fields in dialogs keep working.
        CommandGroup(after: .pasteboard) {
            Button(String(localized: "Move Item Here", bundle: .module)) { perform(.moveHere) }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!isIdle || !supports(.moveHere))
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
                .disabled(model?.activePane.canGoUp != true)
            Button(String(localized: "Open", bundle: .module)) { perform(.open) }
                .keyboardShortcut(.downArrow)
                .disabled(model?.activePane.cursor == nil)
            // ⌃PageDown like Total Commander: opens any file as an archive, whatever its name.
            Button(String(localized: "Open as Archive", bundle: .module)) { perform(.openArchive) }
                .keyboardShortcut(.pageDown, modifiers: .control)
                .disabled(model?.archives == nil || model?.activePane.cursorItem.map { $0.kind == .directory } ?? true)
            Divider()
            ForEach(model?.sidebar.favorites ?? []) { item in
                Button(item.title) { model?.open(item.path) }
                    .keyboardShortcut(item.shortcut)
            }
        }
    }

    private var undoTitle: String {
        guard isIdle, let title = model?.history.undoTitle else { return String(localized: "Undo", bundle: .module) }
        return String(localized: "Undo \(title)", bundle: .module)
    }

    private var redoTitle: String {
        guard isIdle, let title = model?.history.redoTitle else { return String(localized: "Redo", bundle: .module) }
        return String(localized: "Redo \(title)", bundle: .module)
    }

    /// File operations when the panes have the keyboard; otherwise the usual text undo of the
    /// dialog's field, sent through the responder chain like the standard menu item would.
    private func undoOrRedo(isUndo: Bool) {
        guard let model, isIdle else {
            NSApp.sendAction(Selector(isUndo ? "undo:" : "redo:"), to: nil, from: nil)
            return
        }
        Task {
            if isUndo {
                await model.history.undo()
            } else {
                await model.history.redo()
            }
        }
    }

    /// The window is showing panes, not a dialog (whose text field owns the keyboard).
    private var isIdle: Bool {
        guard let model else { return false }
        return model.prompt == nil && model.batchRename == nil && model.uninstaller == nil && model.palette == nil
            && model.operations.questions.isEmpty
    }

    /// The active pane's file systems can do `command` (e.g. no rename where the provider has none).
    private func supports(_ command: PaneCommand) -> Bool {
        model.map { $0.canPerform(command, from: $0.activeSide) } ?? false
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

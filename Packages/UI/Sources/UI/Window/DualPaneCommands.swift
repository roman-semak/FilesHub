import AppKit
import Features
import SwiftUI

/// The menu bar's commands, generated from the command registry and the active keymap
/// (``MenuLayout`` says where each item goes). They act on the active pane of the key window.
///
/// SwiftUI builds menu shortcuts when it evaluates `body`. Reading `keymap.keymap` here makes the
/// `@Observable` store a dependency, so the menus are rebuilt whenever the keymap changes.
public struct DualPaneCommands: Commands {
    @FocusedValue(\.dualPane) private var model: DualPaneViewModel?
    private let keymap: KeymapStore?

    /// Creates the commands. Without a store the default keymap is used.
    public init(keymap: KeymapStore? = nil) {
        self.keymap = keymap
    }

    public var body: some Commands {
        let active = keymap?.keymap ?? .standard
        CommandGroup(after: .newItem) {
            MenuItems(entries: MenuLayout.tabs, model: model, keymap: active)
        }
        CommandGroup(after: .newItem) {
            MenuItems(entries: MenuLayout.file, model: model, keymap: active)
        }
        CommandGroup(replacing: .printItem) {
            MenuItems(entries: MenuLayout.print, model: model, keymap: active)
        }
        CommandGroup(replacing: .undoRedo) {
            MenuItems(entries: MenuLayout.undoRedo, model: model, keymap: active)
        }
        CommandGroup(after: .pasteboard) {
            MenuItems(entries: MenuLayout.pasteboard, model: model, keymap: active)
        }
        CommandGroup(after: .sidebar) {
            MenuItems(entries: MenuLayout.view, model: model, keymap: active)
        }
        CommandMenu(String(localized: "Go", bundle: .module)) {
            MenuItems(entries: MenuLayout.goMenu, model: model, keymap: active)
            ForEach(model?.sidebar.allFavorites ?? []) { item in
                Button(item.title) { model?.open(item.path) }
                    .keyboardShortcut(item.shortcut)
            }
        }
        CommandMenu(String(localized: "Commands", bundle: .module)) {
            MenuItems(entries: MenuLayout.commands, model: model, keymap: active)
        }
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

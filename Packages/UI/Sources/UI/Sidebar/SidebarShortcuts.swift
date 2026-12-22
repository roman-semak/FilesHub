import Features

/// The "Keyboard Shortcuts" block at the bottom of the sidebar: the commands people reach for most, with
/// the keys the active keymap gives them. Titles and keys come from the registry, so a customised or
/// switched keymap shows up without any list of keys kept here.
enum SidebarShortcuts {
    /// One line of the block.
    struct Row: Identifiable, Equatable {
        let command: KeymapCommand
        let title: String
        /// The keys, as the palette and Settings draw them (`F5`, `⌘⌫`).
        let keys: String

        var id: String {
            command.id
        }
    }

    /// The commands worth a place in the block, in the order they are shown.
    static let commands: [KeymapCommand] = [
        .pane(.switchPane), .pane(.open), .pane(.quickLook), .pane(.view), .pane(.edit),
        .pane(.copyToOtherPane), .pane(.moveToOtherPane), .pane(.newFolder), .pane(.newFile), .pane(.rename),
        .pane(.trash), .pane(.deletePermanently), .pane(.copyItems), .pane(.paste), .window(.undo),
        .pane(.pinFolder), .pane(.toggleHidden), .pane(.viewAsList), .pane(.viewAsIcons), .pane(.viewAsGrid),
        .pane(.zoomIn),
        .pane(.zoomOut), .pane(.search), .window(.quickOpen), .pane(.newTab),
    ]

    /// The rows for `keymap`; a command without a key is left out.
    static func rows(for keymap: Keymap, commands: [KeymapCommand] = commands) -> [Row] {
        commands.compactMap { command in
            guard let shortcut = keymap.displayShortcut(for: command) else { return nil }
            return Row(command: command, title: command.info.title, keys: shortcut.displayString)
        }
    }
}

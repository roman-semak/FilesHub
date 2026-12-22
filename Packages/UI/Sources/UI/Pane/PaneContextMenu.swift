import AppKit

/// One line of a pane's right-click menu.
enum ContextMenuEntry {
    case divider
    case command(ContextMenuItem)
}

/// A command in a right-click menu, with everything the table needs to draw it.
struct ContextMenuItem {
    let command: KeymapCommand
    let title: String
    /// SF Symbol name.
    let symbol: String
    let isEnabled: Bool
}

extension DualPaneViewModel {
    /// The lines of the right-click menu: on a file or folder (`onItem`), or on the empty part of the pane.
    /// Titles and enabled state are the menu bar's (``MenuItems``), so the two never disagree.
    func contextMenuEntries(onItem: Bool) -> [ContextMenuEntry] {
        let layout = onItem ? MenuLayout.itemContextMenu : MenuLayout.emptyContextMenu
        return layout.map { entry in
            switch entry {
            case .divider:
                .divider
            case let .command(command):
                .command(ContextMenuItem(
                    command: command,
                    title: MenuItems.title(of: command, model: self),
                    symbol: command.info.symbol,
                    isEnabled: MenuItems.isEnabled(command, model: self)
                ))
            }
        }
    }
}

extension PaneNSTableView {
    /// Builds the menu for a right-click on `row` (`-1` for the empty part of the pane).
    ///
    /// The row is selected first, like Finder does, so Trash or Rename act on what was clicked and
    /// not on an older selection. A row inside the current selection keeps the whole selection.
    /// The pane is made active before the lines are asked for, because the commands (and their
    /// enabled state) are those of the active pane.
    func contextMenu(atRow row: Int) -> NSMenu? {
        guard !isRenaming, let contextMenuEntries else { return nil }
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        onFocus?()
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        } else if row < 0 {
            // Like Finder: a click on empty space selects nothing, so New Folder there means the shown folder.
            deselectAll(nil)
        }
        let entries = contextMenuEntries(row >= 0)
        guard !entries.isEmpty else { return nil }
        return ContextMenuBuilder.menu(from: entries, target: self, action: #selector(runContextCommand(_:)))
    }

    @objc func runContextCommand(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? KeymapCommand {
            onCommand?(command)
        }
    }
}

/// Builds the `NSMenu` of a right-click from its lines. The table and the tile view share it, so both show
/// the same menu.
@MainActor
enum ContextMenuBuilder {
    /// A menu whose items call `action` on `target` with the command in `representedObject`.
    static func menu(from entries: [ContextMenuEntry], target: AnyObject, action: Selector) -> NSMenu {
        // Enabled state comes from the model, not from AppKit's responder-chain validation.
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .divider:
                menu.addItem(.separator())
            case let .command(item):
                let menuItem = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
                menuItem.target = target
                menuItem.representedObject = item.command
                menuItem.isEnabled = item.isEnabled
                menuItem.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
                menu.addItem(menuItem)
            }
        }
        return menu
    }
}

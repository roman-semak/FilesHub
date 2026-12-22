import AppKit
import Features

/// A base keymap the user's changes sit on. Onboarding and Settings ▸ Keyboard let the user pick one.
public enum KeymapPreset: String, CaseIterable, Sendable, Identifiable {
    /// Total Commander's function keys plus Finder's ⌘ shortcuts (the default).
    case totalCommander
    /// Finder habits: Return renames, ⌘O / ⌘↓ open, Backspace doesn't go up, and fewer bare F-keys.
    case finderLike

    /// The id saved in `keymap.json`.
    public var id: String {
        rawValue
    }

    /// The preset's name.
    public var title: String {
        switch self {
        case .totalCommander: String(localized: "Total Commander", bundle: .module)
        case .finderLike: String(localized: "Finder-like", bundle: .module)
        }
    }

    /// The preset's keymap, every command in ``KeymapCommand/allCases`` order.
    public var keymap: Keymap {
        Keymap(KeymapCommand.allCases.map { command in
            Keymap.Binding(command: command.id, shortcuts: spec(for: command).compactMap(KeyShortcut.init(parsing:)))
        })
    }

    /// The preset's shortcuts in `keymap.json` spelling, the one shown in menus first.
    func spec(for command: KeymapCommand) -> [String] {
        let base = switch command {
        case let .pane(pane): Self.totalCommander(pane)
        case let .window(window): Self.totalCommander(window)
        // Plugin commands bring their own defaults (see ``KeymapStore/ExtraCommand``).
        case .plugin: [String]()
        }
        guard self == .finderLike else { return base }
        return Self.finderChanges[command] ?? base
    }

    /// Where Finder-like differs from Total Commander.
    private static let finderChanges: [KeymapCommand: [String]] = [
        .pane(.open): ["cmd+down", "cmd+o"],
        .pane(.rename): ["return", "shift+f6"],
        .pane(.goUp): ["cmd+up"],
        .pane(.newFolder): ["shift+cmd+n"],
        .pane(.trash): ["cmd+backspace"],
        .pane(.deletePermanently): ["opt+cmd+backspace"],
    ]

    // Today's defaults: the menu shortcut first, then the pane's extra keys. One flat switch
    // over every case, so its "complexity" is just its length.
    // swiftlint:disable:next cyclomatic_complexity
    private static func totalCommander(_ command: PaneCommand) -> [String] {
        switch command {
        case .open: ["cmd+down", "return", "enter"]
        case .goUp: ["cmd+up", "backspace"]
        case .back: ["cmd+["]
        case .forward: ["cmd+]"]
        case .switchPane: ["tab", "shift+tab"]
        case .toggleHidden: ["shift+cmd+."]
        case .reload: ["cmd+r"]
        case .quickLook: ["cmd+y", "space"]
        case .calculateSizes: ["opt+cmd+s", "opt+space"]
        case .expand: ["right"]
        case .collapse: ["left"]
        case .newTab: ["cmd+t"]
        case .closeTab: ["ctrl+w"]
        case .nextTab: ["shift+cmd+]", "ctrl+tab"]
        case .previousTab: ["shift+cmd+[", "ctrl+shift+tab"]
        case .copyToOtherPane: ["f5"]
        case .edit: ["f4"]
        case .moveToOtherPane: ["f6"]
        case .rename: ["shift+f6", "f2"]
        case .batchRename: ["ctrl+m"]
        case .newFolder: ["shift+cmd+n", "f7"]
        case .newFile: ["opt+cmd+n"]
        case .trash: ["cmd+backspace", "f8"]
        case .deletePermanently: ["opt+cmd+backspace", "shift+f8"]
        case .copyItems: ["cmd+c"]
        case .paste: ["cmd+v"]
        case .moveHere: ["opt+cmd+v"]
        case .search: ["cmd+f", "opt+f7"]
        case .uninstallApp: []
        case .openInTerminal: ["ctrl+opt+t"]
        case .view: ["f3"]
        case .editBuiltIn: ["shift+f4"]
        case .openArchive: ["ctrl+pagedown"]
        case .createArchive: ["opt+f5"]
        case .exitArchive: []
        case .pinFolder: ["ctrl+cmd+t"]
        case .pinCurrentFolder: []
        case .viewAsList: ["cmd+1"]
        case .viewAsIcons: ["cmd+2"]
        case .viewAsGrid: ["cmd+3"]
        case .zoomIn: ["cmd+=", "shift+cmd+="]
        case .zoomOut: ["cmd+-"]
        case .zoomReset: ["cmd+0"]
        }
    }

    private static func totalCommander(_ command: WindowCommand) -> [String] {
        switch command {
        case .quickOpen: ["cmd+p"]
        case .compareFolders: ["ctrl+cmd+c"]
        case .connectToServer: ["shift+cmd+k"]
        case .undo: ["cmd+z"]
        case .redo: ["shift+cmd+z"]
        case .mountInFinder, .unmountFromFinder: []
        case .showSearchResults: ["shift+cmd+return"]
        }
    }
}

public extension Keymap {
    /// The default keymap (``KeymapPreset/totalCommander``, no user changes).
    static var standard: Keymap {
        KeymapPreset.totalCommander.keymap
    }

    /// Shortcuts no command may take: macOS's, and the app's own that live outside the keymap
    /// (the palette and the Go menu's places).
    static var reserved: [ReservedShortcut] {
        let app: [(String, String)] = [
            ("cmd+k", String(localized: "Command Palette…", bundle: .module)),
            ("shift+cmd+p", String(localized: "Command Palette…", bundle: .module)),
            ("shift+cmd+h", String(localized: "Home", bundle: .module)),
            ("shift+cmd+d", String(localized: "Desktop", bundle: .module)),
            ("shift+cmd+o", String(localized: "Documents", bundle: .module)),
            ("opt+cmd+l", String(localized: "Downloads", bundle: .module)),
            ("shift+cmd+a", String(localized: "Applications", bundle: .module)),
        ]
        return ReservedShortcut.system(
            copyCommand: KeymapCommand.pane(.copyItems).id, pasteCommand: KeymapCommand.pane(.paste).id
        ) + app.compactMap { ReservedShortcut.reserve($0.0, $0.1) }
    }

    /// The command a key press runs, if any.
    /// Caps Lock and Fn (set on F-keys and arrows) don't matter.
    func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> KeymapCommand? {
        guard let shortcut = KeyShortcut(keyCode: keyCode, modifiers: KeyShortcut.Modifiers(modifiers)) else {
            return nil
        }
        return command(for: shortcut).flatMap(KeymapCommand.init(id:))
    }

    /// The pane command a key press runs, if it runs one.
    func paneCommand(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> PaneCommand? {
        guard case let .pane(command) = command(keyCode: keyCode, modifiers: modifiers) else { return nil }
        return command
    }

    /// The shortcut a menu item for `command` shows: the first one it owns that a menu can hold.
    func menuShortcut(for command: KeymapCommand) -> KeyShortcut? {
        ownedShortcuts(for: command.id).first(where: \.isMenuEligible)
    }

    /// The shortcut the palette and Settings show: the menu's, else the first one it owns.
    func displayShortcut(for command: KeymapCommand) -> KeyShortcut? {
        menuShortcut(for: command) ?? primaryShortcut(for: command.id)
    }
}

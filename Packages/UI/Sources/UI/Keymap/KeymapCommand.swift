import Features
import Plugins

/// Every command a shortcut can run: a pane command, a window command or a plugin command. Its
/// ``id`` is the stable string used in `keymap.json` and the palette's recents (`pane.newFolder`,
/// `window.quickOpen`, `plugin.tools.copyNames`); it comes from the enum case name, so renaming a
/// case breaks saved keymaps (a test pins the list).
public enum KeymapCommand: Hashable, Sendable, CaseIterable, Identifiable {
    /// A ``PaneCommand``.
    case pane(PaneCommand)
    /// A ``WindowCommand``.
    case window(WindowCommand)
    /// A command of an enabled plugin. These come and go at run time, so they aren't in
    /// ``allCases``; ``KeymapStore/allCommands`` adds them.
    case plugin(PluginCommandID)

    /// Every built-in command, pane commands first; this order decides who owns a shared shortcut.
    public static var allCases: [KeymapCommand] {
        PaneCommand.allCases.map(pane) + WindowCommand.allCases.map(window)
    }

    /// The stable id, e.g. `pane.newFolder`.
    public var id: String {
        switch self {
        case let .pane(command): "pane.\(command.rawValue)"
        case let .window(command): "window.\(command.rawValue)"
        case let .plugin(command): command.fullID
        }
    }

    /// The command with this id, if any.
    public init?(id: String) {
        if id.hasPrefix("pane."), let command = PaneCommand(rawValue: String(id.dropFirst(5))) {
            self = .pane(command)
        } else if id.hasPrefix("window."), let command = WindowCommand(rawValue: String(id.dropFirst(7))) {
            self = .window(command)
        } else if let command = PluginCommandID(id) {
            self = .plugin(command)
        } else {
            return nil
        }
    }

    /// Title, symbol, category and requirement. A plugin command's real title comes from its
    /// manifest (``KeymapStore/title(of:)``); here it falls back to its id.
    public var info: CommandInfo {
        switch self {
        case let .pane(command): command.info
        case let .window(command): command.info
        case let .plugin(command):
            CommandInfo(command.commandID, symbol: "puzzlepiece.extension", category: .plugins, requires: .idle)
        }
    }
}

public extension DualPaneViewModel {
    /// Whether `command` can run now (the same check the palette and the menus use).
    func isAvailable(_ command: KeymapCommand) -> Bool {
        switch command {
        case let .pane(pane): isAvailable(pane)
        case let .window(window): canPerform(window)
        case let .plugin(plugin): canRunPluginCommand(plugin)
        }
    }

    /// Runs `command` from the pane at `side`.
    func perform(_ command: KeymapCommand, from side: Side) {
        switch command {
        case let .pane(pane): perform(pane, from: side)
        case let .window(window): perform(window)
        case let .plugin(plugin): runPluginCommand(plugin, from: side)
        }
    }
}

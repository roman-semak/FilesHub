import Features

/// Every command a shortcut can run: a pane command or a window command. Its ``id`` is the
/// stable string used in `keymap.json` and the palette's recents (`pane.newFolder`,
/// `window.quickOpen`); it comes from the enum case name, so renaming a case breaks saved keymaps
/// (a test pins the list).
public enum KeymapCommand: Hashable, Sendable, CaseIterable, Identifiable {
    /// A ``PaneCommand``.
    case pane(PaneCommand)
    /// A ``WindowCommand``.
    case window(WindowCommand)

    /// Every command, pane commands first; this order decides who owns a shared shortcut.
    public static var allCases: [KeymapCommand] {
        PaneCommand.allCases.map(pane) + WindowCommand.allCases.map(window)
    }

    /// The stable id, e.g. `pane.newFolder`.
    public var id: String {
        switch self {
        case let .pane(command): "pane.\(command.rawValue)"
        case let .window(command): "window.\(command.rawValue)"
        }
    }

    /// The command with this id, if any.
    public init?(id: String) {
        if id.hasPrefix("pane."), let command = PaneCommand(rawValue: String(id.dropFirst(5))) {
            self = .pane(command)
        } else if id.hasPrefix("window."), let command = WindowCommand(rawValue: String(id.dropFirst(7))) {
            self = .window(command)
        } else {
            return nil
        }
    }

    /// Title, symbol, category and requirement.
    public var info: CommandInfo {
        switch self {
        case let .pane(command): command.info
        case let .window(command): command.info
        }
    }
}

public extension DualPaneViewModel {
    /// Whether `command` can run now (the same check the palette and the menus use).
    func isAvailable(_ command: KeymapCommand) -> Bool {
        switch command {
        case let .pane(pane): isAvailable(pane)
        case let .window(window): canPerform(window)
        }
    }

    /// Runs `command` from the pane at `side`.
    func perform(_ command: KeymapCommand, from side: Side) {
        switch command {
        case let .pane(pane): perform(pane, from: side)
        case let .window(window): perform(window)
        }
    }
}

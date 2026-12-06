import Features
import Plugins

public extension KeymapStore {
    /// A command added at run time: a plugin command, with its title and default shortcuts.
    struct ExtraCommand: Equatable, Sendable {
        /// The command (`.plugin(...)`).
        public let command: KeymapCommand
        /// Its title.
        public let title: String
        /// Where it comes from (the plugin's name).
        public let subtitle: String
        /// The shortcuts it has until the user changes them.
        public let defaultShortcuts: [KeyShortcut]

        /// Creates an extra command.
        public init(command: KeymapCommand, title: String, subtitle: String, defaultShortcuts: [KeyShortcut]) {
            self.command = command
            self.title = title
            self.subtitle = subtitle
            self.defaultShortcuts = defaultShortcuts
        }
    }

    /// Every command a shortcut can run: the built-in ones, then the plugin commands.
    var allCommands: [KeymapCommand] {
        KeymapCommand.allCases + extraCommands.map(\.command)
    }

    /// The command's title; a plugin command's comes from its manifest.
    func title(of command: KeymapCommand) -> String {
        extraCommands.first { $0.command == command }?.title ?? command.info.title
    }

    /// Keeps the plugin commands bindable: applies `plugins`' commands now and whenever they change.
    func follow(_ plugins: PluginManager) {
        // `[weak self]`: the manager may outlive this store in tests; it must not keep it alive.
        plugins.onCommandsChanged = { [weak self] commands in
            self?.setExtraCommands(Self.extraCommands(for: commands))
        }
        setExtraCommands(Self.extraCommands(for: plugins.commands))
    }

    /// Plugin commands as extra commands. A manifest shortcut that doesn't parse or is reserved
    /// (⌘Q, the palette…) is dropped; the user can still bind one in Settings ▸ Keyboard.
    static func extraCommands(for commands: [PluginManager.Command]) -> [ExtraCommand] {
        commands.map { command in
            let id = KeymapCommand.plugin(command.id)
            let shortcut = command.shortcut.flatMap(KeyShortcut.init(parsing:)).flatMap { shortcut in
                ReservedShortcut.match(shortcut, for: id.id, in: Keymap.reserved) == nil ? shortcut : nil
            }
            return ExtraCommand(
                command: id, title: command.title, subtitle: command.pluginName,
                defaultShortcuts: shortcut.map { [$0] } ?? []
            )
        }
    }
}

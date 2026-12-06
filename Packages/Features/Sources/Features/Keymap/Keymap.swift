/// Which command each shortcut runs: command id → shortcuts, in a fixed command order.
///
/// Ids are stable strings such as `pane.newFolder` or `window.quickOpen`; the UI package defines
/// them. A command can have several shortcuts; the first one it owns is its primary (shown in
/// menus and the palette). When two commands share a shortcut (only possible through a hand-edited
/// `keymap.json`), the command listed first owns it, so a key press always runs exactly one
/// command; ``conflicts`` lists the clash so Settings can show it.
public struct Keymap: Sendable, Equatable {
    /// One command and its shortcuts.
    public struct Binding: Sendable, Equatable {
        /// Command id.
        public let command: String
        /// Shortcuts, the preferred one first.
        public let shortcuts: [KeyShortcut]

        /// Creates a binding.
        public init(command: String, shortcuts: [KeyShortcut]) {
            self.command = command
            self.shortcuts = shortcuts
        }
    }

    /// Every command, in canonical order (that order decides who owns a shared shortcut).
    public private(set) var bindings: [Binding]
    private var positions: [String: Int] = [:]
    private var owners: [KeyShortcut: String] = [:]

    /// Creates a keymap. Duplicate shortcuts within one command are dropped; a command listed
    /// twice keeps its first entry.
    public init(_ bindings: [Binding]) {
        self.bindings = []
        for binding in bindings where positions[binding.command] == nil {
            positions[binding.command] = self.bindings.count
            self.bindings.append(Binding(command: binding.command, shortcuts: Self.unique(binding.shortcuts)))
        }
        rebuildOwners()
    }

    /// The id prefix of commands added at run time by plugins (`plugin.<pluginId>.<commandId>`).
    public static let extensionPrefix = "plugin."

    /// Whether `id` names a plugin command (which may come and go while the app runs).
    public static func isExtensionCommand(_ id: String) -> Bool {
        id.hasPrefix(extensionPrefix)
    }

    /// All command ids, in order.
    public var commands: [String] {
        bindings.map(\.command)
    }

    /// Whether the keymap knows `command`.
    public func contains(_ command: String) -> Bool {
        positions[command] != nil
    }

    /// The shortcuts of `command`, the preferred one first (including ones another command owns).
    public func shortcuts(for command: String) -> [KeyShortcut] {
        positions[command].map { bindings[$0].shortcuts } ?? []
    }

    /// The command a key press runs, if any.
    public func command(for shortcut: KeyShortcut) -> String? {
        owners[shortcut]
    }

    /// The shortcuts that actually run `command`, the preferred one first.
    public func ownedShortcuts(for command: String) -> [KeyShortcut] {
        shortcuts(for: command).filter { owners[$0] == command }
    }

    /// The shortcut shown for `command`: the first one it owns.
    public func primaryShortcut(for command: String) -> KeyShortcut? {
        ownedShortcuts(for: command).first
    }

    /// A copy where `command` has exactly `shortcuts`. Unknown commands are ignored.
    public func setting(_ shortcuts: [KeyShortcut], for command: String) -> Keymap {
        guard let position = positions[command] else { return self }
        var copy = self
        copy.bindings[position] = Binding(command: command, shortcuts: Self.unique(shortcuts))
        copy.rebuildOwners()
        return copy
    }

    /// Shortcuts bound to more than one command, in command order.
    public var conflicts: [KeymapConflict] {
        var users: [KeyShortcut: [String]] = [:]
        var order: [KeyShortcut] = []
        for binding in bindings {
            for shortcut in binding.shortcuts {
                if users[shortcut] == nil {
                    order.append(shortcut)
                }
                users[shortcut, default: []].append(binding.command)
            }
        }
        return order.compactMap { shortcut in
            users[shortcut].flatMap { $0.count > 1 ? KeymapConflict(shortcut: shortcut, commands: $0) : nil }
        }
    }

    /// The conflicts `command` is part of.
    public func conflicts(for command: String) -> [KeymapConflict] {
        conflicts.filter { $0.commands.contains(command) }
    }

    private mutating func rebuildOwners() {
        owners = [:]
        for binding in bindings {
            for shortcut in binding.shortcuts where owners[shortcut] == nil {
                owners[shortcut] = binding.command
            }
        }
    }

    private static func unique(_ shortcuts: [KeyShortcut]) -> [KeyShortcut] {
        var seen = Set<KeyShortcut>()
        return shortcuts.filter { seen.insert($0).inserted }
    }
}

/// One shortcut bound to several commands. The first command owns it.
public struct KeymapConflict: Sendable, Equatable {
    /// The shared shortcut.
    public let shortcut: KeyShortcut
    /// The commands that list it, the owner first.
    public let commands: [String]

    /// The command a key press runs.
    public var owner: String {
        commands[0]
    }
}

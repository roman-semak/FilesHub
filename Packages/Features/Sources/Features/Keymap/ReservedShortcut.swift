/// A shortcut that commands can't take: macOS uses it (⌘Q, ⌘Tab, ⌘Space…) or the app needs it
/// for something outside the keymap (⌘K for the palette).
public struct ReservedShortcut: Sendable, Equatable {
    /// The shortcut.
    public let shortcut: KeyShortcut
    /// What it does, e.g. "Quit".
    public let name: String
    /// A command that may still use it, e.g. ⌘C for "copy items" (it *is* Edit ▸ Copy).
    public let allowedCommand: String?

    /// Creates a reserved shortcut.
    public init(_ shortcut: KeyShortcut, name: String, allowedCommand: String? = nil) {
        self.shortcut = shortcut
        self.name = name
        self.allowedCommand = allowedCommand
    }

    /// The reservation `shortcut` hits when given to `command`, if any.
    public static func match(
        _ shortcut: KeyShortcut, for command: String, in reserved: [ReservedShortcut]
    ) -> ReservedShortcut? {
        reserved.first { $0.shortcut == shortcut && $0.allowedCommand != command }
    }

    /// Shortcuts macOS and the standard menus own.
    /// - Parameters:
    ///   - copyCommand: the command allowed to use ⌘C.
    ///   - pasteCommand: the command allowed to use ⌘V.
    public static func system(copyCommand: String? = nil, pasteCommand: String? = nil) -> [ReservedShortcut] {
        let table: [(String, String)] = [
            ("cmd+q", String(localized: "Quit", bundle: .module)),
            ("cmd+h", String(localized: "Hide", bundle: .module)),
            ("opt+cmd+h", String(localized: "Hide Others", bundle: .module)),
            ("cmd+m", String(localized: "Minimize", bundle: .module)),
            ("cmd+,", String(localized: "Settings", bundle: .module)),
            ("cmd+tab", String(localized: "App Switcher", bundle: .module)),
            ("shift+cmd+tab", String(localized: "App Switcher", bundle: .module)),
            ("cmd+`", String(localized: "Next Window", bundle: .module)),
            ("cmd+space", String(localized: "Spotlight", bundle: .module)),
            ("opt+cmd+space", String(localized: "Spotlight", bundle: .module)),
            ("ctrl+space", String(localized: "Input Source", bundle: .module)),
            ("ctrl+cmd+space", String(localized: "Emoji & Symbols", bundle: .module)),
            ("cmd+w", String(localized: "Close Window", bundle: .module)),
            ("opt+cmd+w", String(localized: "Close All Windows", bundle: .module)),
            ("cmd+n", String(localized: "New Window", bundle: .module)),
            ("opt+cmd+escape", String(localized: "Force Quit", bundle: .module)),
            ("shift+cmd+3", String(localized: "Screenshot", bundle: .module)),
            ("shift+cmd+4", String(localized: "Screenshot", bundle: .module)),
            ("shift+cmd+5", String(localized: "Screenshot", bundle: .module)),
            ("ctrl+cmd+q", String(localized: "Lock Screen", bundle: .module)),
            ("ctrl+cmd+f", String(localized: "Full Screen", bundle: .module)),
            ("ctrl+cmd+s", String(localized: "Show Sidebar", bundle: .module)),
            ("shift+cmd+/", String(localized: "Help", bundle: .module)),
            ("cmd+x", String(localized: "Cut", bundle: .module)),
            ("cmd+a", String(localized: "Select All", bundle: .module)),
        ]
        let edit = [
            ("cmd+c", String(localized: "Copy", bundle: .module), copyCommand),
            ("cmd+v", String(localized: "Paste", bundle: .module), pasteCommand),
        ]
        return table.compactMap { reserve($0.0, $0.1) } + edit.compactMap { reserve($0.0, $0.1, allowing: $0.2) }
    }

    /// A reservation from its `keymap.json` spelling.
    public static func reserve(_ text: String, _ name: String, allowing command: String? = nil) -> ReservedShortcut? {
        KeyShortcut(parsing: text).map { ReservedShortcut($0, name: name, allowedCommand: command) }
    }
}

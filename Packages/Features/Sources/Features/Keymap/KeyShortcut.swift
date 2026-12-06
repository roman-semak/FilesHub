/// A keyboard shortcut: a physical key plus modifiers, e.g. ⇧⌘N or F5.
///
/// Shortcuts are matched by hardware key code, not by character: with a Ukrainian layout the `[`
/// key types "х", so matching characters would break ⌘[ for half our users. Two shortcuts are
/// equal when key code and modifiers match; the drawn ``key`` is only for display.
public struct KeyShortcut: Hashable, Sendable, CustomStringConvertible {
    /// Modifier keys, in the order macOS draws them: ⌃⌥⇧⌘.
    public struct Modifiers: OptionSet, Hashable, Sendable {
        /// Raw bits.
        public let rawValue: Int

        /// Creates modifiers from raw bits.
        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// ⌃
        public static let control = Modifiers(rawValue: 1)
        /// ⌥
        public static let option = Modifiers(rawValue: 2)
        /// ⇧
        public static let shift = Modifiers(rawValue: 4)
        /// ⌘
        public static let command = Modifiers(rawValue: 8)
    }

    /// The key as drawn, e.g. "N", "F5", "⌫", "↑".
    public let key: String
    /// Modifier keys.
    public let modifiers: Modifiers
    /// The hardware key code (ANSI layout positions).
    public let keyCode: UInt16

    /// Creates a shortcut.
    public init(_ key: String, _ modifiers: Modifiers = [], keyCode: UInt16) {
        self.key = key
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    /// A shortcut for a key press, or `nil` for a key the keymap doesn't know (see ``KeyName``).
    public init?(keyCode: UInt16, modifiers: Modifiers) {
        guard let name = KeyName.named(keyCode: keyCode) else { return nil }
        self.init(name.display, modifiers, keyCode: keyCode)
    }

    /// Parses the `keymap.json` form, e.g. `"shift+cmd+n"`, `"f5"`, `"ctrl+pagedown"`.
    /// Case and spaces don't matter; `"option"`, `"alt"`, `"command"` and `"control"` work too.
    public init?(parsing text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyPart = parts.last, let name = KeyName.named(keyPart) else { return nil }
        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            guard let modifier = Self.modifier(named: part), !modifiers.contains(modifier) else { return nil }
            modifiers.insert(modifier)
        }
        self.init(name.display, modifiers, keyCode: name.keyCode)
    }

    /// The `keymap.json` form, modifiers first in a fixed order: `"ctrl+opt+shift+cmd+n"`.
    public var stringValue: String {
        let names = ModifierSpelling.ordered.filter { modifiers.contains($0.modifier) }.map(\.name)
        return (names + [KeyName.named(keyCode: keyCode)?.name ?? "?"]).joined(separator: "+")
    }

    /// The shortcut as drawn in menus, e.g. "⇧⌘N".
    public var displayString: String {
        ModifierSpelling.ordered.filter { modifiers.contains($0.modifier) }.map(\.symbol).joined() + key
    }

    /// Whether the key is a function key (F1–F20).
    public var isFunctionKey: Bool {
        KeyName.named(keyCode: keyCode)?.isFunctionKey ?? false
    }

    /// Same as ``displayString``.
    public var description: String {
        displayString
    }

    public static func == (lhs: KeyShortcut, rhs: KeyShortcut) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }

    private static func modifier(named name: String) -> Modifiers? {
        switch name {
        case "ctrl", "control", "⌃": .control
        case "opt", "option", "alt", "⌥": .option
        case "shift", "⇧": .shift
        case "cmd", "command", "⌘": .command
        default: nil
        }
    }
}

/// One modifier with its symbol and its name in `keymap.json`.
private struct ModifierSpelling {
    let modifier: KeyShortcut.Modifiers
    let symbol: String
    let name: String

    /// The modifiers in drawing order: ⌃⌥⇧⌘.
    static let ordered: [ModifierSpelling] = [
        ModifierSpelling(modifier: .control, symbol: "⌃", name: "ctrl"),
        ModifierSpelling(modifier: .option, symbol: "⌥", name: "opt"),
        ModifierSpelling(modifier: .shift, symbol: "⇧", name: "shift"),
        ModifierSpelling(modifier: .command, symbol: "⌘", name: "cmd"),
    ]
}

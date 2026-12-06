import AppKit

/// A keyboard shortcut as shown next to a command (in the palette, the same as in the menu).
public struct CommandShortcut: Hashable, Sendable {
    /// Modifier keys, in the order macOS draws them: ⌃⌥⇧⌘.
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int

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
    /// The hardware key code, used to check the shortcut against ``PaneKeymap``.
    public let keyCode: UInt16

    /// Creates a shortcut.
    public init(_ key: String, _ modifiers: Modifiers = [], keyCode: UInt16) {
        self.key = key
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    /// The shortcut as text, e.g. "⇧⌘N".
    public var displayString: String {
        let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    /// A spoken form for VoiceOver ("Shift Command N"), since symbols like ⇧ aren't read well.
    public var spokenString: String {
        let names: [(Modifiers, String)] = [
            (.control, String(localized: "Control", bundle: .module)),
            (.option, String(localized: "Option", bundle: .module)),
            (.shift, String(localized: "Shift", bundle: .module)),
            (.command, String(localized: "Command", bundle: .module)),
        ]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: " ")
    }

    /// The modifiers as AppKit flags, to compare with key events and ``PaneKeymap``.
    var eventModifiers: NSEvent.ModifierFlags {
        let pairs: [(Modifiers, NSEvent.ModifierFlags)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
        ]
        return pairs.reduce(into: []) { flags, pair in
            if modifiers.contains(pair.0) {
                flags.insert(pair.1)
            }
        }
    }
}

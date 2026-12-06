import AppKit
import Features

/// A keyboard shortcut as shown next to a command (palette, menus, Settings ▸ Keyboard).
/// The model lives in `Features` (``KeyShortcut``); this name is kept for the palette code.
public typealias CommandShortcut = KeyShortcut

public extension KeyShortcut {
    /// A spoken form for VoiceOver ("Shift Command N"), since symbols like ⇧ aren't read well.
    var spokenString: String {
        let names: [(Modifiers, String)] = [
            (.control, String(localized: "Control", bundle: .module)),
            (.option, String(localized: "Option", bundle: .module)),
            (.shift, String(localized: "Shift", bundle: .module)),
            (.command, String(localized: "Command", bundle: .module)),
        ]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: " ")
    }

    /// Whether a menu item may hold this shortcut. Keys without ⌘ or ⌃ (Return, Tab, Space,
    /// arrows, letters) would steal typing from text fields, so only the pane handles them;
    /// function keys are fine.
    var isMenuEligible: Bool {
        !modifiers.isDisjoint(with: [.command, .control]) || isFunctionKey
    }
}

extension KeyShortcut.Modifiers {
    /// The modifiers of a key event. Caps Lock, Fn (set on F-keys and arrows) and the like are ignored.
    init(_ flags: NSEvent.ModifierFlags) {
        let pairs: [(NSEvent.ModifierFlags, Self)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
        ]
        self = pairs.reduce(into: []) { result, pair in
            if flags.contains(pair.0) {
                result.insert(pair.1)
            }
        }
    }

    /// The modifiers as AppKit flags.
    var eventFlags: NSEvent.ModifierFlags {
        let pairs: [(Self, NSEvent.ModifierFlags)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
        ]
        return pairs.reduce(into: []) { flags, pair in
            if contains(pair.0) {
                flags.insert(pair.1)
            }
        }
    }
}

extension KeyShortcut {
    /// The modifiers as AppKit flags, to compare with key events.
    var eventModifiers: NSEvent.ModifierFlags {
        modifiers.eventFlags
    }
}

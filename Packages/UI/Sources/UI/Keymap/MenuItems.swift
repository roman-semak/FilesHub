import AppKit
import Features
import SwiftUI

/// The menu items of one ``MenuLayout`` section, built from the registry and the keymap.
struct MenuItems: View {
    let entries: [MenuLayout.Entry]
    let model: DualPaneViewModel?
    let keymap: Keymap

    var body: some View {
        // Dividers repeat, so entries are identified by position (the layout never changes at run time).
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            switch entry {
            case .divider:
                Divider()
            case let .command(command):
                Button(MenuItems.title(of: command, model: model)) { MenuItems.run(command, model: model) }
                    .keyboardShortcut(keymap.menuShortcut(for: command)?.swiftUIShortcut)
                    .disabled(!MenuItems.isEnabled(command, model: model))
            }
        }
    }

    /// The item's title. A few say more than the palette: "Undo Copy", "Hide Hidden Files".
    static func title(of command: KeymapCommand, model: DualPaneViewModel?) -> String {
        guard let model else { return command.info.title }
        switch command {
        case .window(.undo):
            guard model.isShowingPanes, let title = model.history.undoTitle else { return command.info.title }
            return String(localized: "Undo \(title)", bundle: .module)
        case .window(.redo):
            guard model.isShowingPanes, let title = model.history.redoTitle else { return command.info.title }
            return String(localized: "Redo \(title)", bundle: .module)
        case .pane(.newFolder), .pane(.newFile):
            return newItemTitle(of: command, model: model)
        case .pane(.pinFolder), .pane(.pinCurrentFolder):
            return pinTitle(of: command, model: model)
        case .pane(.toggleHidden):
            return model.activePane.showsHidden
                ? String(localized: "Hide Hidden Files", bundle: .module)
                : String(localized: "Show Hidden Files", bundle: .module)
        default:
            return command.info.title
        }
    }

    /// "New Folder" / "New File", with where it goes when a folder is selected: `New Folder in "Docs"`.
    private static func newItemTitle(of command: KeymapCommand, model: DualPaneViewModel) -> String {
        guard let folder = model.activePane.newItemFolder else { return command.info.title }
        return command == .pane(.newFolder)
            ? String(localized: "New Folder in \(folder.name)", bundle: .module)
            : String(localized: "New File in \(folder.name)", bundle: .module)
    }

    /// "Add to Favorites" or, for a folder that is pinned already, "Remove from Favorites".
    private static func pinTitle(of command: KeymapCommand, model: DualPaneViewModel) -> String {
        guard case let .pane(pane) = command,
              case .remove? = model.pinAction(pane, from: model.activeSide)
        else { return command.info.title }
        return pane == .pinFolder
            ? String(localized: "Remove from Favorites", bundle: .module)
            : String(localized: "Remove Current Folder from Favorites", bundle: .module)
    }

    /// Enabled when the palette would offer it. Undo / Redo stay enabled while a dialog (or
    /// another window) has the keyboard, for the text field's own undo.
    static func isEnabled(_ command: KeymapCommand, model: DualPaneViewModel?) -> Bool {
        switch command {
        case .window(.undo), .window(.redo):
            guard let model, model.isShowingPanes else { return true }
            return model.isAvailable(command)
        default:
            return model?.isAvailable(command) ?? false
        }
    }

    static func run(_ command: KeymapCommand, model: DualPaneViewModel?) {
        switch command {
        case .window(.undo), .window(.redo):
            guard let model, model.isShowingPanes else {
                // The usual text undo of a dialog's field, sent like the standard menu item would.
                NSApp.sendAction(Selector(command == .window(.undo) ? "undo:" : "redo:"), to: nil, from: nil)
                return
            }
            model.perform(command, from: model.activeSide)
        default:
            guard let model else { return }
            model.perform(command, from: model.activeSide)
        }
    }
}

extension KeyShortcut {
    /// The SwiftUI form for a menu item, or `nil` for keys a menu can't show (keypad Enter).
    var swiftUIShortcut: KeyboardShortcut? {
        keyEquivalent.map { KeyboardShortcut($0, modifiers: swiftUIModifiers) }
    }

    private var swiftUIModifiers: EventModifiers {
        let pairs: [(Modifiers, EventModifiers)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
        ]
        return pairs.reduce(into: []) { result, pair in
            if modifiers.contains(pair.0) {
                result.insert(pair.1)
            }
        }
    }

    private var keyEquivalent: KeyEquivalent? {
        guard let name = KeyName.named(keyCode: keyCode) else { return nil }
        if let special = Self.specialEquivalents[name.name] {
            return special
        }
        if name.isFunctionKey, let number = Int(name.name.dropFirst()) {
            // AppKit represents F-keys as private-use characters, starting at NSF1FunctionKey.
            return UnicodeScalar(UInt16(NSF1FunctionKey + number - 1)).map { KeyEquivalent(Character($0)) }
        }
        guard name.name.count == 1, let character = name.name.first else { return nil }
        return KeyEquivalent(character)
    }

    private static let specialEquivalents: [String: KeyEquivalent] = [
        "return": .return, "tab": .tab, "space": .space, "backspace": .delete, "escape": .escape,
        "forwarddelete": .deleteForward, "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown,
        "left": .leftArrow, "right": .rightArrow, "down": .downArrow, "up": .upArrow,
    ]
}

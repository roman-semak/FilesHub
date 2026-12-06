import AppKit

/// The viewer's keyboard shortcuts.
///
/// | Key | Action |
/// |---|---|
/// | Esc, F3 | close (Esc only when the text has focus, so it still closes the find bar) |
/// | ⌘F / ⌥⌘F | find / find and replace (editor) |
/// | ⌘G / ⇧⌘G / ⌘E | next / previous match, use selection for find |
/// | ⌘L | go to line (or to a position in a paged file) |
/// | ⌘S | save (editor) |
/// | ⌘1 ⌘2 ⌘3 | text / hex / image |
/// | ⌥Z | wrap lines |
/// | ⌥⌘↓ / ⌥⌘↑ | next / previous part of a paged file |
/// | T H I W (read-only viewer) | text / hex / image / wrap, like Total Commander's lister |
extension ViewerWindowController {
    private enum KeyCode {
        static let escape: UInt16 = 53
        static let functionKey3: UInt16 = 99
        static let downArrow: UInt16 = 125
        static let upArrow: UInt16 = 126
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, handlePlainKey(event) {
            return true
        }
        if modifiers == [.command, .option], [KeyCode.downArrow, KeyCode.upArrow].contains(event.keyCode),
           model.isPaged
        {
            let forward = event.keyCode == KeyCode.downArrow
            Task {
                if forward {
                    await model.nextPage()
                } else {
                    await model.previousPage()
                }
            }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == [.option], event.keyCode == 6 { // ⌥Z (key code: the layout may type "ω")
            model.wrapsLines.toggle()
            return true
        }
        return handleCommandKey(key, modifiers: modifiers)
    }

    private func handlePlainKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case KeyCode.functionKey3:
            window?.performClose(nil)
            return true
        case KeyCode.escape:
            // In the find bar's field Esc closes the bar; elsewhere it closes the window.
            guard window?.firstResponder === model.textView else { return false }
            window?.performClose(nil)
            return true
        default:
            guard !model.isEditable, window?.firstResponder === model.textView else { return false }
            return handleListerKey(event.charactersIgnoringModifiers?.lowercased() ?? "")
        }
    }

    /// Single-letter keys of the read-only viewer.
    private func handleListerKey(_ key: String) -> Bool {
        switch key {
        case "t": Task { await model.show(.text) }
        case "h": Task { await model.show(.hex) }
        case "i": Task { await model.show(.image) }
        case "w": model.wrapsLines.toggle()
        default: return false
        }
        return true
    }

    private func handleCommandKey(_ key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        if let action = findAction(key, modifiers: modifiers) {
            finder(action)
            return true
        }
        switch (key, modifiers) {
        case ("l", [.command]): Task { await goToLine() }
        case ("s", [.command]) where model.isEditable: Task { await save() }
        case ("1", [.command]): Task { await model.show(.text) }
        case ("2", [.command]): Task { await model.show(.hex) }
        case ("3", [.command]): Task { await model.show(.image) }
        default: return false
        }
        return true
    }

    /// The find-bar action for ⌘F, ⌥⌘F, ⌘G, ⇧⌘G and ⌘E.
    private func findAction(_ key: String, modifiers: NSEvent.ModifierFlags) -> NSTextFinder.Action? {
        switch (key, modifiers) {
        case ("f", [.command]): .showFindInterface
        case ("f", [.command, .option]) where model.isEditable: .showReplaceInterface
        case ("g", [.command]): .nextMatch
        case ("g", [.command, .shift]): .previousMatch
        case ("e", [.command]): .setSearchString
        default: nil
        }
    }

    /// Runs a find-bar action. `NSTextView` reads the action from the sender's `tag`, as if it came
    /// from the standard Find menu.
    private func finder(_ action: NSTextFinder.Action) {
        guard let textView = model.textView else { return }
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        window?.makeFirstResponder(textView)
        textView.performTextFinderAction(sender)
    }
}

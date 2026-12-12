import AppKit

/// The field a name is edited in. It lies over the row's name, and decides how editing ends.
///
/// It is its own delegate: AppKit reports Return, Escape and Tab to a text field's delegate as
/// "commands" (`doCommandBy:`), which is where they are intercepted.
final class RenameField: NSTextField, NSTextFieldDelegate {
    enum Outcome: Equatable {
        /// Rename to this. `refocus` is `false` when the user clicked somewhere else.
        case commit(String, refocus: Bool)
        case cancel
    }

    let session: RenameSession
    var onEnd: ((Outcome) -> Void)?
    private var isFinished = false

    init(session: RenameSession, font: NSFont) {
        self.session = session
        super.init(frame: .zero)
        stringValue = session.item.name
        self.font = font
        isEditable = true
        isSelectable = true
        isBezeled = true
        bezelStyle = .squareBezel
        drawsBackground = true
        // One line that scrolls sideways: a long name must not wrap out of the row.
        usesSingleLineMode = true
        cell?.isScrollable = true
        cell?.wraps = false
        delegate = self
        setAccessibilityLabel(String(localized: "New name for \(session.item.name)", bundle: .module))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    /// Stops reporting: the pane is taking the field away itself.
    func abandon() {
        isFinished = true
    }

    private func finish(_ outcome: Outcome) {
        guard !isFinished else { return }
        isFinished = true
        onEnd?(outcome)
    }

    func control(_: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)),
             #selector(insertTab(_:)), #selector(insertBacktab(_:)):
            // Tab commits, as in Finder. Left to AppKit it would move focus to the other pane.
            finish(.commit(textView.string, refocus: true))
        case #selector(cancelOperation(_:)):
            finish(.cancel)
        default:
            return false
        }
        return true
    }

    /// Editing ended some other way: the user clicked elsewhere. Like Finder, that commits.
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        finish(.commit(stringValue, refocus: false))
    }

    // MARK: Keys

    /// Views see a key press before the menu bar does. While typing, the app's menu shortcuts
    /// (⌘⌫ Trash, ⌘↓ open, Return in the Finder-like preset…) must reach the text, not the files.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, let editor = currentEditor(), window?.firstResponder === editor,
              !Self.isForTheApp(event)
        else { return super.performKeyEquivalent(with: event) }
        // F-keys are swallowed: the text system would open word completion on F5.
        if !Self.isFunctionKey(event) {
            editor.keyDown(with: event)
        }
        return true
    }

    /// Edit ▸ Copy, Paste, Undo… act on the text through the menu, and quitting or closing the
    /// window stays possible.
    private static func isForTheApp(_ event: NSEvent) -> Bool {
        // `byApplyingModifiers: .command` gives the Latin letter on a Cyrillic layout, like menus do.
        let key = event.characters(byApplyingModifiers: .command)?.lowercased() ?? ""
        return switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
        case .command: ["a", "c", "v", "x", "z", "q", "w", "h", "m", "n", ","].contains(key)
        case [.command, .shift]: key == "z"
        case [.command, .option]: key == "h"
        default: false
        }
    }

    private static func isFunctionKey(_ event: NSEvent) -> Bool {
        guard let key = event.specialKey else { return false }
        return (NSEvent.SpecialKey.f1.rawValue ... NSEvent.SpecialKey.f35.rawValue).contains(key.rawValue)
    }
}

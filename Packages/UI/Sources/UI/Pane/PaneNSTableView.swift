import AppKit

/// `NSTableView` with pane-specific keyboard handling and focus reporting.
///
/// Subclassing is the AppKit way to intercept keys: `keyDown` gets every key press while the table
/// is first responder. Keys without a binding fall through to `super`, which keeps arrow keys,
/// Page Up/Down and type-to-select working.
final class PaneNSTableView: NSTableView {
    /// Receives bound keys.
    var onCommand: ((PaneCommand) -> Void)?
    /// Called when the table becomes first responder (clicked, or focused by Tab).
    var onFocus: (() -> Void)?
    /// Whether this pane should own keyboard focus. Applied once the table is in a window.
    var wantsFocus = false

    override func keyDown(with event: NSEvent) {
        if let command = PaneKeymap.command(keyCode: event.keyCode, modifiers: event.modifierFlags) {
            onCommand?(command)
        } else {
            super.keyDown(with: event)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocus?()
        }
        return accepted
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded()
    }

    /// Takes keyboard focus if this is the active pane and it doesn't have focus yet.
    func focusIfNeeded() {
        guard wantsFocus, let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }
}

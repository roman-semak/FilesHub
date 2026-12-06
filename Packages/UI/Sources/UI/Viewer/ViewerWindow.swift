import AppKit

/// The viewer's window. It sees every key press first, so the viewer's shortcuts (Esc, F3, ⌘F, ⌘S…)
/// work no matter which view has focus and before the main menu's items with the same keys
/// (⌘F is "Find Files…" in the file manager windows).
final class ViewerWindow: NSWindow {
    /// Handles a key press; returns `true` if it did.
    var keyHandler: ((NSEvent) -> Bool)?

    /// Key equivalents (keys with ⌘ and function keys) arrive here before the main menu sees them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyHandler?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Plain keys (Esc, F3, letters in the read-only viewer) arrive here before the focused view.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

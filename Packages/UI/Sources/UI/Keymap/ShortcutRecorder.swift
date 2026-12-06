import AppKit
import Features

/// Catches the next key press of the app while a shortcut is being recorded.
///
/// `NSEvent.addLocalMonitorForEvents` sees key events before windows and menus do; returning
/// `nil` swallows the event, so ⌘Q or ⌘W are recorded (and refused) instead of quitting.
@MainActor
final class ShortcutRecorder {
    private var monitor: Any?

    /// Starts listening. `onKey` gets a shortcut, `nil` for a key the keymap can't use;
    /// `onCancel` runs for a plain Escape.
    func start(onKey: @escaping @MainActor (KeyShortcut?) -> Void, onCancel: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread; the compiler can't see that through the closure type.
            MainActor.assumeIsolated {
                let modifiers = KeyShortcut.Modifiers(event.modifierFlags)
                if event.keyCode == 53, modifiers.isEmpty {
                    onCancel()
                } else {
                    onKey(KeyShortcut(keyCode: event.keyCode, modifiers: modifiers))
                }
            }
            return nil
        }
    }

    /// Stops listening.
    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}

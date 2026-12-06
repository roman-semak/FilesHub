import AppKit
import SwiftUI

/// The palette's search field. An AppKit text field, because SwiftUI's `TextField` on macOS hands
/// ↑/↓/Return/Esc to its field editor before `onKeyPress` sees them; the delegate's
/// `doCommandBy` gets every one of them reliably.
struct PaletteSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// ↑/↓ (±1) and Page Up/Down (±8).
    let onMove: (Int) -> Void
    /// Return; `true` when ⌘ is held.
    let onSubmit: (_ withCommand: Bool) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.font = .systemFont(ofSize: 18)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: FocusingTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteSearchField

        init(parent: PaletteSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let event = NSApp.currentEvent
            let withCommand = event?.modifierFlags.contains(.command) == true
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): parent.onMove(-8)
            case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): parent.onMove(8)
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(withCommand)
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            default:
                // ⌘Return has no text binding: the field editor reports `noop:`.
                guard event?.keyCode == 36 || event?.keyCode == 76 else { return false }
                parent.onSubmit(withCommand)
            }
            return true
        }
    }
}

/// A text field that takes keyboard focus as soon as it is in a window.
final class FocusingTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // Next turn of the run loop: the sheet's own first-responder setup would otherwise win.
        Task { @MainActor [weak self] in
            window.makeFirstResponder(self)
        }
    }
}

import AppKit

/// The questions a viewer/editor window asks, as sheets on that window.
@MainActor
enum ViewerAlerts {
    enum CloseAnswer {
        case save, discard, cancel
    }

    enum ConflictAnswer {
        case overwrite, reload, cancel
    }

    /// "Save changes before closing?"
    static func unsavedChanges(name: String, on window: NSWindow) async -> CloseAnswer {
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes to “\(name)”?", bundle: .module)
        alert.informativeText = String(localized: "Your changes will be lost if you don’t save them.", bundle: .module)
        alert.addButton(withTitle: String(localized: "Save", bundle: .module))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
        let discard = alert.addButton(withTitle: String(localized: "Don’t Save", bundle: .module))
        discard.hasDestructiveAction = true
        switch await alert.beginSheetModal(for: window) {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    /// "The file changed on disk": overwrite it, reload it (losing the edits), or cancel.
    static func conflict(name: String, on window: NSWindow) async -> ConflictAnswer {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(
            localized: "“\(name)” was changed by another app since you opened it.",
            bundle: .module
        )
        alert.informativeText = String(
            localized: "Overwrite it with your version, or reload it and lose your changes?",
            bundle: .module
        )
        let overwrite = alert.addButton(withTitle: String(localized: "Overwrite", bundle: .module))
        overwrite.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
        alert.addButton(withTitle: String(localized: "Reload", bundle: .module))
        switch await alert.beginSheetModal(for: window) {
        case .alertFirstButtonReturn: return .overwrite
        case .alertThirdButtonReturn: return .reload
        default: return .cancel
        }
    }

    /// Shows an error.
    static func failure(_ message: String, on window: NSWindow) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The file couldn’t be saved.", bundle: .module)
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK", bundle: .module))
        _ = await alert.beginSheetModal(for: window)
    }

    /// Asks for a whole number (go to line). `nil` if cancelled or not a number.
    static func askNumber(_ title: String, prompt: String, on window: NSWindow) async -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.setAccessibilityLabel(prompt)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Go", bundle: .module))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
        alert.window.initialFirstResponder = field
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return Int(field.stringValue.trimmingCharacters(in: .whitespaces))
    }
}

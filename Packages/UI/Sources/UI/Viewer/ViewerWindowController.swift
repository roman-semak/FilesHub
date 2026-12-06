import AppKit
import Features
import SwiftUI

/// One viewer (F3) or editor (⇧F4) window: SwiftUI content in an AppKit window, so it can be
/// opened from a pane command without a SwiftUI scene, handle keys first, and veto closing.
@MainActor
final class ViewerWindowController: NSWindowController, NSWindowDelegate {
    let model: ViewerModel
    /// Called once the window closed, so the owner can let go of it.
    var onClose: ((ViewerWindowController) -> Void)?
    /// Set while closing after the user answered the unsaved-changes question.
    private var closeConfirmed = false

    init(model: ViewerModel) {
        self.model = model
        let window = ViewerWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = NSHostingController(rootView: ViewerView(model: model))
        window.setContentSize(NSSize(width: 900, height: 640))
        window.title = model.name
        window.subtitle = model.wantsEditing
            ? String(localized: "Editor", bundle: .module)
            : String(localized: "Viewer", bundle: .module)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("DualPaneViewer")
        super.init(window: window)
        window.delegate = self
        window.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        model.onDirtyChange = { [weak window] dirty in window?.isDocumentEdited = dirty }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    /// Shows the window and starts loading the file.
    func present() {
        window?.center()
        showWindow(nil)
        Task { await model.load() }
    }

    // MARK: Closing

    func windowShouldClose(_: NSWindow) -> Bool {
        guard model.isDirty, !closeConfirmed else { return true }
        Task { await confirmClose() }
        return false
    }

    func windowWillClose(_: Notification) {
        onClose?(self)
    }

    /// Asks Save / Don't Save / Cancel, then closes unless cancelled.
    /// - Returns: whether the window closed.
    @discardableResult
    func confirmClose() async -> Bool {
        guard let window else { return true }
        let answer = await ViewerAlerts.unsavedChanges(name: model.name, on: window)
        switch answer {
        case .save:
            guard await save() else { return false }
        case .discard:
            break
        case .cancel:
            return false
        }
        closeConfirmed = true
        window.close()
        return true
    }

    // MARK: Saving

    /// Saves, asking what to do if the file changed on disk. Returns whether the text is saved.
    @discardableResult
    func save() async -> Bool {
        guard let window, model.isEditable else { return false }
        switch await model.save() {
        case .saved:
            return true
        case let .failed(message):
            await ViewerAlerts.failure(message, on: window)
            return false
        case .conflict:
            switch await ViewerAlerts.conflict(name: model.name, on: window) {
            case .overwrite:
                let outcome = await model.save(overwritingChanges: true)
                if case let .failed(message) = outcome {
                    await ViewerAlerts.failure(message, on: window)
                }
                return outcome == .saved
            case .reload:
                await model.reload()
                return false
            case .cancel:
                return false
            }
        }
    }

    // MARK: Go to

    func goToLine() async {
        guard let window, let textView = model.textView else { return }
        if model.isPaged {
            guard let percent = await ViewerAlerts.askNumber(
                String(localized: "Go to Position", bundle: .module),
                prompt: String(localized: "Percent of the file (0–100):", bundle: .module), on: window
            ), let size = model.file?.size else { return }
            await model.goToOffset(Int64(Double(size) * Double(min(100, max(0, percent))) / 100))
            return
        }
        guard let line = await ViewerAlerts.askNumber(
            String(localized: "Go to Line", bundle: .module),
            prompt: String(localized: "Line number:", bundle: .module), on: window
        ) else { return }
        let text = textView.string as NSString
        let location = LineLocator.location(ofLine: line, in: text)
        let range = text.lineRange(for: NSRange(location: location, length: 0))
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
        window.makeFirstResponder(textView)
    }
}

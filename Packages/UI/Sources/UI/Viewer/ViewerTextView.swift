import AppKit
import Features
import SwiftUI

/// The text area of a viewer/editor window: an `NSTextView` (SwiftUI's `TextEditor` has no find
/// bar, no non-contiguous layout and no hooks for colouring, and slows down on big files).
struct ViewerTextView: NSViewRepresentable {
    let model: ViewerModel
    let wrapsLines: Bool
    let isEditable: Bool

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: ViewerModel
        let colorizer = SyntaxColorizer()
        var wrapsLines: Bool?

        init(model: ViewerModel) {
            self.model = model
        }

        /// `NSTextViewDelegate` isn't main-actor bound; text views only call it on the main thread.
        nonisolated func textDidChange(_: Notification) {
            MainActor.assumeIsolated {
                model.textDidChange()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 on purpose: layout-manager temporary attributes (cheap colouring) and
        // non-contiguous layout (only lays out what's visible) keep multi-megabyte files fast.
        let textView = NSTextView(usingTextLayoutManager: false)
        configure(textView)
        textView.delegate = context.coordinator
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        let coordinator = context.coordinator
        coordinator.colorizer.attach(textView)
        model.onContentChange = { [weak model, weak coordinator] in
            guard let model, let coordinator else { return }
            coordinator.colorizer.highlightAll(
                language: model.mode == .text ? model.language : nil, limit: ViewerModel.highlightLimit
            )
        }
        model.attach(textView)
        apply(wrapsLines, to: textView, in: scrollView, coordinator: coordinator)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        apply(wrapsLines, to: textView, in: scrollView, coordinator: context.coordinator)
    }

    private func configure(_ textView: NSTextView) {
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.setAccessibilityLabel(String(localized: "File content", bundle: .module))
    }

    private func apply(_ wraps: Bool, to textView: NSTextView, in scrollView: NSScrollView, coordinator: Coordinator) {
        guard coordinator.wrapsLines != wraps, let container = textView.textContainer else { return }
        coordinator.wrapsLines = wraps
        let unlimited = CGFloat.greatestFiniteMagnitude
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = !wraps
        container.widthTracksTextView = wraps
        if wraps {
            let width = scrollView.contentSize.width
            container.containerSize = NSSize(width: width, height: unlimited)
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        } else {
            container.containerSize = NSSize(width: unlimited, height: unlimited)
        }
    }
}

import AppKit
import Features

/// Colours an `NSTextView` with ``SyntaxHighlighter`` tokens and keeps the colours up to date while
/// the user types.
///
/// Colours are layout-manager *temporary attributes*: they aren't part of the text, so they don't
/// create undo steps, don't mark the document edited, and adapt to light/dark mode at draw time
/// (system colours are dynamic). After an edit only the range from ``HighlightPlanner`` is redone.
@MainActor
final class SyntaxColorizer: NSObject, NSTextStorageDelegate {
    /// Marks coloured ranges with their token kind, to know later whether an edit hit a multi-line token.
    private static let tokenKey = NSAttributedString.Key("app.dualpane.syntaxToken")
    /// Bigger re-colour ranges run in the background instead of on the keystroke.
    private static let synchronousLimit = 200_000

    private weak var textView: NSTextView?
    private var highlighter: SyntaxHighlighter?
    private var pendingEdit: NSRange?
    private var generation = 0

    /// Starts colouring `textView`.
    func attach(_ textView: NSTextView) {
        self.textView = textView
        textView.textStorage?.delegate = self
    }

    /// Sets the language (`nil` = no colours) and colours the whole text.
    func highlightAll(language: SyntaxLanguage?, limit: Int) {
        let length = textView?.textStorage?.length ?? 0
        let wanted = length <= limit ? language : nil
        if wanted != highlighter?.language {
            highlighter = wanted.map(SyntaxHighlighter.init(language:))
        }
        recolourEverything()
    }

    private func recolourEverything() {
        generation += 1
        guard let storage = textView?.textStorage else { return }
        let whole = NSRange(location: 0, length: storage.length)
        clear(whole)
        guard let highlighter else { return }
        let text = storage.string
        let expected = generation
        Task {
            let tokens = await Self.tokens(text, highlighter)
            // An edit or new content since: these tokens are stale, a newer run will come.
            guard expected == generation else { return }
            apply(tokens)
        }
    }

    /// Runs the regexes off the main actor: `@concurrent` makes this async function always run on
    /// the global executor, so a few megabytes of text don't freeze the window.
    @concurrent
    private nonisolated static func tokens(_ text: String, _ highlighter: SyntaxHighlighter) async -> [SyntaxToken] {
        highlighter.tokens(in: text)
    }

    // MARK: NSTextStorageDelegate

    /// AppKit calls this in the middle of processing an edit, before the layout manager catches up,
    /// so the work is deferred to the next turn of the main actor. `nonisolated` because the
    /// protocol isn't main-actor bound; text storages of text views are only edited on the main thread.
    nonisolated func textStorage(
        _: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength _: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            noteEdit(editedRange)
        }
    }

    private func noteEdit(_ range: NSRange) {
        let isFirst = pendingEdit == nil
        pendingEdit = pendingEdit.map { NSUnionRange($0, range) } ?? range
        if isFirst {
            Task { self.flushEdits() }
        }
    }

    private func flushEdits() {
        guard let edited = pendingEdit else { return }
        pendingEdit = nil
        guard let highlighter, let storage = textView?.textStorage,
              let layoutManager = textView?.layoutManager else { return }
        let text = storage.string as NSString
        let whole = NSRange(location: 0, length: text.length)
        let clamped = NSIntersectionRange(edited, whole)
        let lines = text.lineRange(for: NSRange(location: min(edited.location, text.length), length: clamped.length))
        var tokenRange = NSRange()
        let insideToken = text.length > 0 && layoutManager.temporaryAttribute(
            Self.tokenKey, atCharacterIndex: min(lines.location, text.length - 1), effectiveRange: &tokenRange
        ) != nil && NSMaxRange(tokenRange) > NSMaxRange(lines)
        let range = HighlightPlanner.range(
            toRehighlight: clamped, in: text, language: highlighter.language, wasInsideMultilineToken: insideToken
        )
        if range.length > Self.synchronousLimit {
            recolourEverything()
            return
        }
        // A full run still computing would paint over this edit with stale ranges: start it again.
        generation += 1
        clear(range)
        apply(highlighter.tokens(in: text, range: range))
    }

    // MARK: Painting

    private func clear(_ range: NSRange) {
        guard let layoutManager = textView?.layoutManager, range.length > 0 else { return }
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        layoutManager.removeTemporaryAttribute(Self.tokenKey, forCharacterRange: range)
    }

    private func apply(_ tokens: [SyntaxToken]) {
        guard let layoutManager = textView?.layoutManager, let length = textView?.textStorage?.length else { return }
        for token in tokens where NSMaxRange(token.range) <= length {
            layoutManager.addTemporaryAttributes(
                [.foregroundColor: Self.color(token.kind), Self.tokenKey: token.kind.rawValue],
                forCharacterRange: token.range
            )
        }
    }

    /// System colours: they have light, dark and high-contrast variants built in.
    static func color(_ kind: SyntaxTokenKind) -> NSColor {
        switch kind {
        case .keyword: .systemPink
        case .string: .systemRed
        case .comment: .systemGray
        case .number: .systemBlue
        case .tag: .systemTeal
        case .attribute: .systemOrange
        }
    }
}

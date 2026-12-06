import AppKit
import Features
import Testing
@testable import UI

@MainActor
struct SyntaxColorizerTests {
    private func color(at index: Int, in textView: NSTextView) -> NSColor? {
        textView.layoutManager?.temporaryAttribute(
            .foregroundColor,
            atCharacterIndex: index,
            effectiveRange: nil
        ) as? NSColor
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func coloursTheWholeTextThenOnlyEdits() async throws {
        let textView = NSTextView(usingTextLayoutManager: false)
        let colorizer = SyntaxColorizer()
        colorizer.attach(textView)
        textView.string = "let a = 1\n// note\n"
        colorizer.highlightAll(language: .swift, limit: 1000)
        try await waitFor { color(at: 0, in: textView) == SyntaxColorizer.color(.keyword) }
        #expect(color(at: 10, in: textView) == SyntaxColorizer.color(.comment))
        #expect(color(at: 4, in: textView) == nil)

        // Typing "/*" opens a block comment: everything after it turns into comment.
        textView.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "/* ")
        try await waitFor { color(at: 3, in: textView) == SyntaxColorizer.color(.comment) }
        #expect(color(at: 12, in: textView) == SyntaxColorizer.color(.comment))
    }

    @Test func noColoursAboveTheLimit() async throws {
        let textView = NSTextView(usingTextLayoutManager: false)
        let colorizer = SyntaxColorizer()
        colorizer.attach(textView)
        textView.string = "let a = 1\n"
        colorizer.highlightAll(language: .swift, limit: 5)
        try await Task.sleep(for: .milliseconds(50))
        #expect(color(at: 0, in: textView) == nil)
    }
}

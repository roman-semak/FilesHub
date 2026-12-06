import Foundation
import Testing
@testable import Features

struct HighlighterTests {
    /// The tokens of `text` as (kind, substring) pairs, for readable expectations.
    private func tokens(_ language: SyntaxLanguage, _ text: String) -> [(SyntaxTokenKind, String)] {
        let string = text as NSString
        return SyntaxHighlighter(language: language).tokens(in: text)
            .map { ($0.kind, string.substring(with: $0.range)) }
    }

    private func kinds(_ language: SyntaxLanguage, _ text: String, of kind: SyntaxTokenKind) -> [String] {
        tokens(language, text).filter { $0.0 == kind }.map(\.1)
    }

    @Test func everyLanguageCompiles() {
        for language in SyntaxLanguage.allCases {
            #expect(!SyntaxHighlighter(language: language).tokens(in: "a = 1 // x\n").isEmpty || language == .markdown)
        }
    }

    @Test func swift() {
        let code = #"let url = "http://x" // comment"# + "\n/* block\n still */ func f() -> Int { return 0x1F }"
        #expect(kinds(.swift, code, of: .string) == [#""http://x""#])
        #expect(kinds(.swift, code, of: .comment) == ["// comment", "/* block\n still */"])
        #expect(kinds(.swift, code, of: .keyword) == ["let", "func", "return"])
        #expect(kinds(.swift, code, of: .number) == ["0x1F"])
        #expect(kinds(.swift, "@MainActor final class A {}", of: .keyword) == ["@MainActor", "final", "class"])
        #expect(kinds(.swift, "let s = \"\"\"\nmulti \"x\"\n\"\"\"", of: .string) == ["\"\"\"\nmulti \"x\"\n\"\"\""])
    }

    @Test func json() {
        let code = #"{"name": "dual", "n": -1.5e3, "ok": true, "x": null}"#
        #expect(kinds(.json, code, of: .attribute) == [#""name""#, #""n""#, #""ok""#, #""x""#])
        #expect(kinds(.json, code, of: .string) == [#""dual""#])
        #expect(kinds(.json, code, of: .number) == ["-1.5e3", "true", "null"])
    }

    @Test func javascript() {
        let code = "const a = `t ${x}` + 'b'; // c\nexport async function f() { await g(42) }"
        #expect(kinds(.javascript, code, of: .string) == ["`t ${x}`", "'b'"])
        #expect(kinds(.javascript, code, of: .keyword) == ["const", "export", "async", "function", "await"])
        #expect(kinds(.javascript, code, of: .number) == ["42"])
        #expect(kinds(.javascript, code, of: .comment) == ["// c"])
    }

    @Test func python() {
        let code = "def f(x):\n    \"\"\"doc # not comment\"\"\"\n    return x  # real\n@decorator\n"
        #expect(kinds(.python, code, of: .comment) == ["# real"])
        #expect(kinds(.python, code, of: .string) == ["\"\"\"doc # not comment\"\"\""])
        #expect(kinds(.python, code, of: .keyword) == ["def", "return", "@decorator"])
    }

    @Test func shell() {
        let code = "#!/bin/bash\nif [ \"$HOME\" ]; then echo ${PATH} '$x'; fi # done"
        #expect(kinds(.shell, code, of: .comment) == ["#!/bin/bash", "# done"])
        #expect(kinds(.shell, code, of: .attribute) == ["${PATH}"])
        #expect(kinds(.shell, code, of: .string) == ["\"$HOME\"", "'$x'"])
        #expect(kinds(.shell, code, of: .keyword) == ["if", "then", "fi"])
    }

    @Test func markdown() {
        let code = "# Title\nText with `code` and [link](http://x).\n```\nlet x = 1\n```\n"
        #expect(kinds(.markdown, code, of: .keyword) == ["# Title"])
        #expect(kinds(.markdown, code, of: .string) == ["`code`", "```\nlet x = 1\n```"])
        #expect(kinds(.markdown, code, of: .attribute) == ["[link](http://x)"])
    }

    @Test func yaml() {
        let code = "name: app # comment\nitems:\n  - key: \"v\"\n    on: true\nurl: http://a#b\n"
        #expect(kinds(.yaml, code, of: .attribute) == ["name", "items", "  - key", "    on", "url"])
        #expect(kinds(.yaml, code, of: .comment) == ["# comment"])
        #expect(kinds(.yaml, code, of: .number) == ["true"])
    }

    @Test func htmlAndCSS() {
        let html = #"<!-- c --><a href="x">t</a>"#
        #expect(kinds(.html, html, of: .comment) == ["<!-- c -->"])
        #expect(kinds(.html, html, of: .tag) == ["<a", ">", "</a", ">"])
        #expect(kinds(.html, html, of: .attribute) == ["href"])
        let css = "a { color: #fff; margin: 10px !important } /* c */"
        #expect(kinds(.css, css, of: .attribute) == ["color", "margin"])
        #expect(kinds(.css, css, of: .number) == ["#fff", "10px"])
        #expect(kinds(.css, css, of: .comment) == ["/* c */"])
    }

    @Test func cFamily() {
        let code = "#include <stdio.h>\nint main(void) { char c = 'x'; return 0; }"
        #expect(kinds(.cFamily, code, of: .keyword) == ["#include", "int", "void", "char", "return"])
        #expect(kinds(.cFamily, code, of: .string) == ["'x'"])
    }

    @Test func languageDetection() {
        #expect(SyntaxLanguage.detect(fileName: "main.swift") == .swift)
        #expect(SyntaxLanguage.detect(fileName: "App.TSX") == .javascript)
        #expect(SyntaxLanguage.detect(fileName: "Makefile") == .shell)
        #expect(SyntaxLanguage.detect(fileName: "run", firstLine: "#!/usr/bin/env python3") == .python)
        #expect(SyntaxLanguage.detect(fileName: "run", firstLine: "#!/bin/zsh") == .shell)
        #expect(SyntaxLanguage.detect(fileName: "notes.txt") == nil)
    }

    @Test func rangeHighlightMatchesFullHighlight() {
        let text = "let a = 1\nlet b = \"two\" // three\nlet c = 3\n" as NSString
        let highlighter = SyntaxHighlighter(language: .swift)
        let line = text.lineRange(for: NSRange(location: 12, length: 0))
        let full = highlighter.tokens(in: text as String).filter { NSLocationInRange($0.range.location, line) }
        #expect(highlighter.tokens(in: text, range: line) == full)
    }

    @Test func incrementalRangeIsTheEditedLines() {
        let text = "let a = 1\nlet b = 2\nlet c = 3\n" as NSString
        let range = HighlightPlanner.range(toRehighlight: NSRange(location: 14, length: 1), in: text, language: .swift)
        #expect(range == NSRange(location: 10, length: 10))
    }

    @Test func incrementalRangeStartsAtAnUnclosedBlockComment() {
        let text = "a\n/* open\nmiddle\nend */\nb\n" as NSString
        let range = HighlightPlanner.range(toRehighlight: NSRange(location: 12, length: 1), in: text, language: .swift)
        #expect(range.location == 2)
        #expect(NSMaxRange(range) == 17)
    }

    @Test func incrementalRangeRunsToTheEndWhenADelimiterIsTyped() {
        let text = "a\nb /* x\nc\nd\n" as NSString
        let range = HighlightPlanner.range(toRehighlight: NSRange(location: 4, length: 2), in: text, language: .swift)
        #expect(range == NSRange(location: 2, length: text.length - 2))
        let removed = HighlightPlanner.range(
            toRehighlight: NSRange(location: 0, length: 0), in: text, language: .swift, wasInsideMultilineToken: true
        )
        #expect(NSMaxRange(removed) == text.length)
    }

    @Test func symmetricDelimitersCountOccurrences() {
        let text = "```\ncode\n```\ntext\n```\nmore\n" as NSString
        #expect(HighlightPlanner.unclosedOpener(open: "```", close: "```", before: 14, in: text) == nil)
        #expect(HighlightPlanner.unclosedOpener(open: "```", close: "```", before: 24, in: text) == 18)
    }
}

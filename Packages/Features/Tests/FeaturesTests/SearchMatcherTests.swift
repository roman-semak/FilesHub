import Core
import Foundation
import Testing
@testable import Features

struct NameMatcherTests {
    private func matches(_ pattern: NamePattern, _ name: String) throws -> Bool {
        try NameMatcher(pattern).matches(name)
    }

    @Test func emptyPatternMatchesEverything() throws {
        #expect(try NameMatcher(nil).matches("anything"))
        #expect(try matches(NamePattern(""), "x"))
    }

    @Test func substringIgnoresCaseUnlessAsked() throws {
        #expect(try matches(NamePattern("REPORT"), "annual-report.pdf"))
        #expect(try !matches(NamePattern("REPORT", isCaseSensitive: true), "annual-report.pdf"))
        #expect(try matches(NamePattern("Звіт"), "річний звіт.docx"))
    }

    @Test func globMatchesTheWholeName() throws {
        let glob = NamePattern("*.swift", mode: .glob)
        #expect(try matches(glob, "main.swift"))
        #expect(try matches(glob, "Main.SWIFT"))
        #expect(try !matches(glob, "main.swift.bak"))
        #expect(try matches(NamePattern("file?.txt", mode: .glob), "file1.txt"))
        #expect(try !matches(NamePattern("file?.txt", mode: .glob), "file10.txt"))
        #expect(try !matches(NamePattern("*.swift", mode: .glob, isCaseSensitive: true), "Main.SWIFT"))
    }

    @Test func globAlternativesAndClasses() throws {
        let glob = NamePattern("*.md; *.txt", mode: .glob)
        #expect(try matches(glob, "readme.md"))
        #expect(try matches(glob, "notes.txt"))
        #expect(try !matches(glob, "image.png"))
        #expect(try matches(NamePattern("img[0-9].png", mode: .glob), "img7.png"))
        #expect(try !matches(NamePattern("img[!0-9].png", mode: .glob), "img7.png"))
        #expect(try matches(NamePattern("img[!0-9].png", mode: .glob), "imgx.png"))
    }

    @Test func globTreatsRegexCharactersLiterally() throws {
        #expect(try matches(NamePattern("a+b (1).txt", mode: .glob), "a+b (1).txt"))
        #expect(try !matches(NamePattern("a.b", mode: .glob), "axb"))
        // An unclosed bracket is a literal character.
        #expect(try matches(NamePattern("[draft", mode: .glob), "[draft"))
    }

    @Test func regexSearchesAnywhereInTheName() throws {
        #expect(try matches(NamePattern("^IMG_\\d{4}", mode: .regex), "img_2024.jpg"))
        #expect(try !matches(NamePattern("^IMG_\\d{4}", mode: .regex, isCaseSensitive: true), "img_2024.jpg"))
        #expect(try matches(NamePattern("\\d+", mode: .regex), "v12-final"))
    }

    @Test func invalidRegexIsReported() {
        #expect(throws: SearchError.self) { try NameMatcher(NamePattern("(unclosed", mode: .regex)) }
    }

    @Test func exclusionsIgnoreCase() throws {
        let exclusions = try #require(try NameMatcher.exclusions(["node_modules", " *.o ", ""]))
        #expect(exclusions.matches("Node_Modules"))
        #expect(exclusions.matches("main.o"))
        #expect(!exclusions.matches("main.c"))
        #expect(try NameMatcher.exclusions([" "]) == nil)
    }
}

struct LineScannerTests {
    private func scan(_ text: String, for pattern: ContentPattern, chunk: Int) throws -> LineScanner.Step {
        try scan(Data(text.utf8), for: pattern, chunk: chunk)
    }

    private func scan(_ data: Data, for pattern: ContentPattern, chunk: Int) throws -> LineScanner.Step {
        var scanner = try LineScanner(matcher: LineMatcher(pattern))
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            let step = scanner.feed(data.subdata(in: offset ..< end))
            if step != .needMore {
                return step
            }
            offset = end
        }
        return scanner.finish()
    }

    @Test(arguments: [1, 2, 3, 5, 7, 64, 100_000])
    func findsMatchesAcrossChunkBoundaries(chunk: Int) throws {
        let text = "first line\nsecond line has the needle here\nthird\n"
        let step = try scan(text, for: ContentPattern("NEEDLE"), chunk: chunk)
        #expect(step == .match(ContentMatch(lineNumber: 2, preview: "second line has the needle here")))
    }

    @Test(arguments: [1, 3, 4096])
    func multiByteCharactersSplitAcrossChunks(chunk: Int) throws {
        let text = "рядок\nтут є Голка, і ще\r\nкінець"
        let step = try scan(text, for: ContentPattern("голка"), chunk: chunk)
        #expect(step == .match(ContentMatch(lineNumber: 2, preview: "тут є Голка, і ще")))
    }

    @Test func lastLineWithoutNewline() throws {
        #expect(try scan("a\nb\nlast", for: ContentPattern("last"), chunk: 2) == .match(
            ContentMatch(lineNumber: 3, preview: "last")
        ))
        #expect(try scan("a\nb\n", for: ContentPattern("zzz"), chunk: 2) == .needMore)
        #expect(try scan("", for: ContentPattern("zzz"), chunk: 2) == .needMore)
    }

    @Test func caseSensitivityAndRegex() throws {
        #expect(try scan("Hello", for: ContentPattern("hello", isCaseSensitive: true), chunk: 3) == .needMore)
        let regex = ContentPattern("v\\d+\\.\\d+", isRegex: true)
        #expect(try scan("x\nversion v2.10 out", for: regex, chunk: 4) == .match(
            ContentMatch(lineNumber: 2, preview: "version v2.10 out")
        ))
    }

    @Test func binaryFilesAreSkipped() throws {
        var data = Data("needle".utf8)
        data.append(0)
        data.append(contentsOf: Array(repeating: 0x41, count: 10000))
        #expect(try scan(data, for: ContentPattern("needle"), chunk: 1000) == .binary)
        // Short files are sniffed when they end.
        #expect(try scan(Data([0x6E, 0, 0x6E]), for: ContentPattern("n"), chunk: 1) == .binary)
    }

    @Test func utf16WithByteOrderMark() throws {
        var data = Data([0xFF, 0xFE])
        try data.append(#require("one\ntwo needle\n".data(using: .utf16LittleEndian)))
        #expect(try scan(data, for: ContentPattern("needle"), chunk: 3) == .match(
            ContentMatch(lineNumber: 2, preview: "two needle")
        ))
        var bigEndian = Data([0xFE, 0xFF])
        try bigEndian.append(#require("needle".data(using: .utf16BigEndian)))
        #expect(try scan(bigEndian, for: ContentPattern("needle"), chunk: 5) == .match(
            ContentMatch(lineNumber: 1, preview: "needle")
        ))
    }

    @Test func nonUTF8LinesFallBackToWindows1251() throws {
        let data = try #require("Привіт світ".data(using: .windowsCP1251))
        #expect(try scan(data, for: ContentPattern("світ"), chunk: 4) == .match(
            ContentMatch(lineNumber: 1, preview: "Привіт світ")
        ))
    }

    @Test func hugeLineIsMatchedInOverlappingPieces() throws {
        let padding = String(repeating: "x", count: LineScanner.maxLineLength + 10)
        let text = padding + "needle" + padding
        let step = try scan(text, for: ContentPattern("needle"), chunk: 64 * 1024)
        guard case let .match(match) = step else {
            Issue.record("no match")
            return
        }
        #expect(match.lineNumber == 1)
        #expect(match.preview.contains("needle"))
    }

    @Test func previewIsShortenedAroundTheMatch() {
        let line = String(repeating: "a", count: 100) + "MATCH" + String(repeating: "b", count: 300)
        let range = line.range(of: "MATCH")
        let preview = range.map { LineMatcher.preview(of: line, around: $0) } ?? ""
        #expect(preview.hasPrefix("…"))
        #expect(preview.hasSuffix("…"))
        #expect(preview.contains("MATCH"))
        #expect(preview.count <= LineMatcher.previewLength + 2)
    }
}

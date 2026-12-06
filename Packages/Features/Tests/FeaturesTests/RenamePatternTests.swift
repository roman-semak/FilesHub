import Core
import Foundation
import Testing
@testable import Features

/// Tokens, ranges, counters, dates, find & replace and case changes.
struct RenamePatternTests {
    private let utc = TimeZone(identifier: "UTC") ?? .current

    private func file(_ path: String, modified: Date? = nil, folder: Bool = false) throws -> FileItem {
        try FileItem(path: VFSPath(path), kind: folder ? .directory : .file, modified: modified)
    }

    private func rename(_ path: String, _ rules: RenameRules, index: Int = 0, modified: Date? = nil) throws -> String {
        try RenameFormatter(rules: rules, timeZone: utc).newName(for: file(path, modified: modified), index: index)
    }

    // MARK: Parser

    @Test func parsesTokensLiteralsAndEscapes() throws {
        let pattern = try RenamePattern("x[[[N]-[e2-3][C:5::3]]")
        #expect(pattern.tokens == [
            .text("x["),
            .name(.all),
            .text("-"),
            .ext(CharacterRange(start: 2, end: 3)),
            .counter(CounterOverride(start: 5, step: nil, width: 3)),
            .text("]"),
        ])
    }

    @Test func rejectsBadPatterns() {
        #expect(throws: BatchRenameError.unclosedBracket) { try RenamePattern("a[N") }
        #expect(throws: BatchRenameError.unknownToken("[X]")) { try RenamePattern("[X]") }
        #expect(throws: BatchRenameError.unknownToken("[]")) { try RenamePattern("[]") }
        #expect(throws: BatchRenameError.invalidRange("[N0]")) { try RenamePattern("[N0]") }
        #expect(throws: BatchRenameError.invalidRange("[N2-x]")) { try RenamePattern("[N2-x]") }
        #expect(throws: BatchRenameError.invalidCounter("[C:a]")) { try RenamePattern("[C:a]") }
        #expect(throws: BatchRenameError.invalidCounter("[C:1:1:99]")) { try RenamePattern("[C:1:1:99]") }
        #expect(throws: BatchRenameError.unknownToken("[D1]")) { try RenamePattern("[D1]") }
    }

    // MARK: Tokens

    @Test func nameExtensionAndParent() throws {
        #expect(try rename("/photos/IMG_1.jpeg", RenameRules(namePattern: "[P]-[N]", extensionPattern: "[E]"))
            == "photos-IMG_1.jpeg")
        #expect(try rename("/a.txt", RenameRules(namePattern: "[P][N]")) == "a.txt", "root has no name")
        #expect(try rename("/d/a.txt", RenameRules(extensionPattern: "")) == "a", "empty extension drops the dot")
        #expect(try rename("/d/.zshrc", RenameRules(namePattern: "[N]_old")) == ".zshrc_old")
    }

    @Test func substrings() throws {
        let name = "/d/abcdefgh.txt"
        #expect(try rename(name, RenameRules(namePattern: "[N2-5]")) == "bcde.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N3]")) == "c.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N6-]")) == "fgh.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N-3-]")) == "fgh.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N2,3]")) == "bcd.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N1--2]")) == "abcdefg.txt")
        #expect(try rename(name, RenameRules(namePattern: "[N5-50]")) == "efgh.txt", "clamped")
        #expect(try rename(name, RenameRules(namePattern: "x[N20-30]")) == "x.txt", "outside → empty")
        #expect(try rename(name, RenameRules(extensionPattern: "[E1]")) == "abcdefgh.t")
        #expect(try rename("/d/ÿéü.txt", RenameRules(namePattern: "[N2]")) == "é.txt", "characters, not bytes")
    }

    @Test func counters() throws {
        let rules = RenameRules(namePattern: "f[C]", counter: CounterSettings(start: 8, step: 2, width: 3))
        #expect(try rename("/d/a.txt", rules, index: 0) == "f008.txt")
        #expect(try rename("/d/a.txt", rules, index: 2) == "f012.txt")
        let inline = RenameRules(namePattern: "[C:10:5:2]_[C::-1]")
        #expect(try rename("/d/a.txt", inline, index: 3) == "25_-2.txt")
        #expect(try rename("/d/a.txt", RenameRules(namePattern: "[C:-5:1:2]"), index: 0) == "-05.txt")
    }

    @Test func dateAndTimeOfModification() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14 22:13:20 UTC
        let rules = RenameRules(namePattern: "[D]_[T]_[N]")
        #expect(try rename("/d/a.txt", rules, modified: date) == "2023-11-14_22.13.20_a.txt")
        #expect(try rename("/d/a.txt", rules) == "__a.txt", "no date known")
    }

    // MARK: Find and replace

    @Test func plainReplaceIsLiteralAndCaseInsensitiveByDefault() throws {
        var rules = RenameRules(replacement: TextReplacement(find: "A.", replace: "$1"))
        rules.scope = .both
        #expect(try rename("/d/a.b a.c.txt", rules) == "$1b $1c.txt")
        rules.replacement.caseSensitive = true
        #expect(try rename("/d/a.b a.c.txt", rules) == "a.b a.c.txt")
    }

    @Test func regexWithCaptureGroups() throws {
        let rules = RenameRules(replacement: TextReplacement(
            find: #"(\d+)-(\w+)"#, replace: "$2_$1", mode: .regex
        ))
        #expect(try rename("/d/2024-holiday.jpg", rules) == "holiday_2024.jpg")
        let bad = RenameRules(replacement: TextReplacement(find: "(", mode: .regex))
        #expect(throws: BatchRenameError.invalidRegex("(")) { try RenameFormatter(rules: bad) }
    }

    @Test func scopeDecidesWhereReplaceAndCaseApply() throws {
        let replacement = TextReplacement(find: "txt", replace: "md")
        #expect(try rename("/d/txt.txt", RenameRules(replacement: replacement, scope: .name)) == "md.txt")
        #expect(try rename("/d/txt.txt", RenameRules(replacement: replacement, scope: .ext)) == "txt.md")
        #expect(try rename("/d/txt.txt", RenameRules(replacement: replacement, scope: .both)) == "md.md")
        #expect(try rename("/d/a.TXT", RenameRules(caseChange: .lower, scope: .ext)) == "a.txt")
    }

    // MARK: Case

    @Test func caseChanges() {
        #expect(CaseChange.lower.apply(to: "My FILE") == "my file")
        #expect(CaseChange.upper.apply(to: "My file") == "MY FILE")
        #expect(CaseChange.title.apply(to: "my_file-NAME o'neil 2nd") == "My_File-Name O'neil 2nd")
        #expect(CaseChange.firstLetter.apply(to: "1. my FILE") == "1. My file")
        #expect(CaseChange.unchanged.apply(to: "MiXed") == "MiXed")
    }

    // MARK: Names

    @Test func splittingNames() {
        #expect(NameParts("a.tar.gz", isDirectory: false) == NameParts(stem: "a.tar", ext: "gz"))
        #expect(NameParts(".zshrc", isDirectory: false) == NameParts(stem: ".zshrc", ext: ""))
        #expect(NameParts("a.", isDirectory: false) == NameParts(stem: "a.", ext: ""))
        #expect(NameParts("v1.2 beta", isDirectory: false) == NameParts(stem: "v1.2 beta", ext: ""))
        #expect(NameParts("Folder.app", isDirectory: true) == NameParts(stem: "Folder.app", ext: ""))
    }
}

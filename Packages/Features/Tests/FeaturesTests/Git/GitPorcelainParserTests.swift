import Foundation
import Testing
@testable import Features

/// Porcelain v2 fixtures, written the way `git status --porcelain=v2 -z --branch` prints them.
struct GitPorcelainParserTests {
    private let hashes = "100644 100644 100644 "
        + String(repeating: "1", count: 40) + " " + String(repeating: "2", count: 40)

    /// Joins records the way `-z` does: each one ends with a NUL.
    private func output(_ records: [String]) -> Data {
        Data(records.map { $0 + "\0" }.joined().utf8)
    }

    @Test func branchHeaders() throws {
        let report = try GitPorcelainParser.parse(output([
            "# branch.oid 0123456789abcdef0123456789abcdef01234567",
            "# branch.head feature/git-column",
            "# branch.upstream origin/feature/git-column",
            "# branch.ab +3 -12",
            "# stash 2",
        ]))
        #expect(report.branch == GitBranchStatus(
            head: "feature/git-column",
            commit: "0123456789abcdef0123456789abcdef01234567",
            upstream: "origin/feature/git-column",
            ahead: 3,
            behind: 12
        ))
        #expect(report.entries.isEmpty)
    }

    @Test func detachedAndInitialHeads() throws {
        let detached = try GitPorcelainParser.parse(output(["# branch.oid abcdef1234567", "# branch.head (detached)"]))
        #expect(detached.branch.head == nil)
        #expect(detached.branch.displayName.contains("abcdef1"))
        let initial = try GitPorcelainParser.parse(output(["# branch.oid (initial)", "# branch.head main"]))
        #expect(initial.branch.commit == nil)
        #expect(initial.branch.displayName == "main")
    }

    @Test func ordinaryRecords() throws {
        let report = try GitPorcelainParser.parse(output([
            "1 .M N... \(hashes) src/main.swift",
            "1 M. N... \(hashes) staged.txt",
            "1 A. N... 000000 100644 100644 0000000 1111111 new file.txt",
            "1 .D N... \(hashes) gone.txt",
            "1 D. N... \(hashes) removed.txt",
            "1 .T N... \(hashes) link",
        ]))
        #expect(report.entries.map(\.status) == [.modified, .modified, .added, .deleted, .deleted, .modified])
        #expect(report.entries[2].path == "new file.txt")
    }

    @Test func renameAndCopyTakeTheNextRecordAsOriginal() throws {
        let report = try GitPorcelainParser.parse(output([
            "2 R. N... \(hashes) R100 new name.txt",
            "old name.txt",
            "2 C. N... \(hashes) C75 copy.txt",
            "source.txt",
            "? after.txt",
        ]))
        #expect(report.entries == [
            GitStatusEntry(path: "new name.txt", status: .renamed, originalPath: "old name.txt"),
            GitStatusEntry(path: "copy.txt", status: .added, originalPath: "source.txt"),
            GitStatusEntry(path: "after.txt", status: .untracked),
        ])
    }

    @Test func unmergedRecords() throws {
        let report = try GitPorcelainParser.parse(output([
            "u UU N... 100644 100644 100644 100644 \(String(repeating: "a", count: 40)) "
                + "\(String(repeating: "b", count: 40)) \(String(repeating: "c", count: 40)) both changed.swift",
        ]))
        #expect(report.entries == [GitStatusEntry(path: "both changed.swift", status: .conflicted)])
    }

    @Test func untrackedAndIgnoredWithFolders() throws {
        let report = try GitPorcelainParser.parse(output(["? notes.md", "? build/", "! .DS_Store"]))
        #expect(report.entries == [
            GitStatusEntry(path: "notes.md", status: .untracked),
            GitStatusEntry(path: "build", status: .untracked, isDirectory: true),
            GitStatusEntry(path: ".DS_Store", status: .ignored),
        ])
    }

    @Test func unicodeSpacesAndOddCharactersAreKeptVerbatim() throws {
        let names = ["Документи/звіт 2026.txt", "café/naïve résumé.md", "quote \"and\" tab\there", "line\nbreak"]
        let report = try GitPorcelainParser.parse(output(names.map { "1 .M N... \(hashes) \($0)" }))
        #expect(report.entries.map(\.path) == names)
    }

    @Test func emptyOutputAndUnknownRecords() throws {
        #expect(try GitPorcelainParser.parse(Data()) == GitStatusReport())
        let report = try GitPorcelainParser.parse(output(["x something new", "? kept"]))
        #expect(report.entries.map(\.path) == ["kept"])
    }

    @Test func malformedRecordsThrow() {
        #expect(throws: GitError.self) { try GitPorcelainParser.parse(output(["1 .M N... short"])) }
        #expect(throws: GitError.self) { try GitPorcelainParser.parse(output(["2 R. N... \(hashes) R100 new.txt"])) }
        #expect(throws: GitError.self) { try GitPorcelainParser.parse(output(["?"])) }
    }
}

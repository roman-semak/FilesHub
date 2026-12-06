import Core
import Foundation
import Testing
@testable import Features

/// Per-path lookup and folder rollup.
struct GitStatusSnapshotTests {
    private func snapshot(_ entries: [GitStatusEntry]) throws -> GitStatusSnapshot {
        try GitStatusSnapshot(root: VFSPath("/repo"), report: GitStatusReport(entries: entries))
    }

    private func status(_ snapshot: GitStatusSnapshot, _ path: String) throws -> GitFileStatus? {
        try snapshot.status(of: VFSPath(path))
    }

    @Test func filesAndRolledUpFolders() throws {
        let snap = try snapshot([
            GitStatusEntry(path: "src/ui/view.swift", status: .added),
            GitStatusEntry(path: "docs/readme.md", status: .untracked),
        ])
        #expect(try status(snap, "/repo/src/ui/view.swift") == .added)
        #expect(try status(snap, "/repo/src/ui") == .modified)
        #expect(try status(snap, "/repo/src") == .modified)
        #expect(try status(snap, "/repo/docs") == .modified)
        #expect(try status(snap, "/repo/src/other.swift") == nil)
        #expect(try status(snap, "/repo/clean") == nil)
    }

    @Test func conflictsWinWhenRollingUp() throws {
        let snap = try snapshot([
            GitStatusEntry(path: "a/b/one.txt", status: .modified),
            GitStatusEntry(path: "a/two.txt", status: .conflicted),
        ])
        #expect(try status(snap, "/repo/a") == .conflicted)
        #expect(try status(snap, "/repo/a/b") == .modified)
    }

    @Test func untrackedFolderCoversItsContents() throws {
        let snap = try snapshot([GitStatusEntry(path: "build", status: .untracked, isDirectory: true)])
        #expect(try status(snap, "/repo/build") == .untracked)
        #expect(try status(snap, "/repo/build/x/y.o") == .untracked)
        #expect(try status(snap, "/repo/buildx") == nil)
    }

    @Test func ignoredDoesNotRollUp() throws {
        let snap = try snapshot([GitStatusEntry(path: "dir/.DS_Store", status: .ignored)])
        #expect(try status(snap, "/repo/dir/.DS_Store") == .ignored)
        #expect(try status(snap, "/repo/dir") == nil)
    }

    @Test func samePathTwiceKeepsTheMoreImportant() throws {
        let snap = try snapshot([
            GitStatusEntry(path: "f.txt", status: .deleted),
            GitStatusEntry(path: "f.txt", status: .untracked),
        ])
        #expect(try status(snap, "/repo/f.txt") == .deleted)
    }

    @Test func outsideRepositoryAndGitFolderAreNil() throws {
        let snap = try snapshot([GitStatusEntry(path: "a.txt", status: .modified)])
        #expect(try status(snap, "/elsewhere/a.txt") == nil)
        #expect(try status(snap, "/repo/.git/HEAD") == nil)
        #expect(try status(snap, "/repo") == .modified)
    }

    @Test func precomposedGitNamesMatchDecomposedNamesOnDisk() throws {
        // Git reports NFC (core.precomposeUnicode); a file may be stored NFD.
        let snap = try snapshot([GitStatusEntry(path: "caf\u{E9}.txt", status: .modified)])
        #expect(try status(snap, "/repo/cafe\u{301}.txt") == .modified)
    }
}

import Core
import Foundation
import Operations
import os
import Testing
import VFS
import VFSTestSupport
@testable import Features

struct FolderComparerTests {
    let fixture: CompareFixture

    init() async throws {
        fixture = try await CompareFixture()
    }

    @Test func sizeAndDateUsesTheTolerance() async throws {
        try await fixture.put("rounded.txt", "abc", age: 0, on: .left)
        try await fixture.put("rounded.txt", "abc", age: 1.9, on: .right)
        try await fixture.put("newer.txt", "abc", age: 10, on: .left)
        try await fixture.put("newer.txt", "abc", age: 0, on: .right)
        try await fixture.put("older.txt", "abc", age: 0, on: .left)
        try await fixture.put("older.txt", "abc", age: 5, on: .right)
        try await fixture.putBoth("same.txt", "abc")
        try await fixture.put("size.txt", "abc", on: .left)
        try await fixture.put("size.txt", "abcd", on: .right)

        let result = try await fixture.compare()
        #expect(result.statuses == [
            "newer.txt": .leftNewer, "older.txt": .rightNewer, "rounded.txt": .same,
            "same.txt": .same, "size.txt": .differs,
        ])

        let strict = try await fixture.compare(CompareOptions(dateTolerance: 1))
        #expect(strict.statuses["rounded.txt"] == .rightNewer)
        #expect(strict.statuses["older.txt"] == .rightNewer)
    }

    @Test func contentModeReadsBothFiles() async throws {
        try await fixture.putBoth("equal.txt", "hello world, chunked differently", age: 0)
        try await fixture.put("touched.txt", "same bytes", age: 0, on: .left)
        try await fixture.put("touched.txt", "same bytes", age: 100, on: .right)
        try await fixture.put("edited.txt", "version one", age: 0, on: .left)
        try await fixture.put("edited.txt", "version two", age: 0, on: .right)
        try await fixture.put("later.txt", "version one", age: 50, on: .left)
        try await fixture.put("later.txt", "version two", age: 0, on: .right)

        let result = try await fixture.compare(CompareOptions(mode: .content))
        #expect(result.statuses == [
            "equal.txt": .same, "touched.txt": .same, "edited.txt": .differs, "later.txt": .leftNewer,
        ])
        // Size and date can't see the edit with equal sizes and dates…
        let quick = try await fixture.compare()
        #expect(quick.statuses["edited.txt"] == .same)
        #expect(quick.statuses["touched.txt"] == .rightNewer)
    }

    @Test func contentComparerStopsAtTheShorterFile() async throws {
        try await fixture.put("a.txt", "abcdef", on: .left)
        try await fixture.put("a.txt", "abcdefg", on: .right)
        let leftFile = try fixture.leftRoot.appending("a.txt")
        let rightFile = try fixture.rightRoot.appending("a.txt")
        let equal = try await ContentComparer.equal(
            Location(fixture.leftDisk, leftFile),
            Location(fixture.rightDisk, rightFile)
        )
        #expect(!equal)
    }

    @Test func nameOnlyIgnoresContent() async throws {
        try await fixture.put("a.txt", "one", age: 0, on: .left)
        try await fixture.put("a.txt", "three", age: 99, on: .right)
        let result = try await fixture.compare(CompareOptions(mode: .nameOnly))
        #expect(result.statuses == ["a.txt": .same])
    }

    @Test func nestedTreesAndOneSidedFolders() async throws {
        try await fixture.putBoth("docs/same.txt", "x")
        try await fixture.put("docs/deep/new.txt", "x", on: .left)
        try await fixture.putBoth("docs/deep/keep.txt", "x")
        try await fixture.put("only-left/a.txt", "x", on: .left)
        try await fixture.put("only-right/", on: .right)
        try await fixture.putBoth("equal/x.txt", "x")
        try await fixture.put("clash", "file", on: .left)
        try await fixture.put("clash/", on: .right)

        let result = try await fixture.compare()
        #expect(result.statuses == [
            "clash": .typeMismatch,
            "docs": .differs, "docs/deep": .differs, "docs/deep/keep.txt": .same, "docs/deep/new.txt": .leftOnly,
            "docs/same.txt": .same,
            "equal": .same, "equal/x.txt": .same,
            "only-left": .leftOnly, "only-right": .rightOnly,
        ])
        #expect(result.summary.leftOnly == 2)
        #expect(result.summary.rightOnly == 1)
        #expect(result.summary.typeMismatch == 1)
        #expect(result.summary.same == 3)
        #expect(result.summary.differences == 4)
    }

    @Test func hiddenEntriesAndExcludePatterns() async throws {
        try await fixture.put(".DS_Store", "x", on: .left)
        try await fixture.put("build/out.o", "x", on: .left)
        try await fixture.put("src/a.tmp", "x", on: .right)
        try await fixture.put("src/main.swift", "x", on: .right)
        try await fixture.put("src/gen/x.swift", "x", on: .right)

        let plain = try await fixture.compare()
        #expect(plain.statuses[".DS_Store"] == nil)

        let options = CompareOptions(
            includeHidden: true,
            excludePatterns: CompareOptions.patterns(from: "build; *.tmp, src/gen")
        )
        let result = try await fixture.compare(options)
        #expect(result.statuses == [".DS_Store": .leftOnly, "src": .rightOnly])
        #expect(CompareOptions.patterns(from: " a ;; b,\nc ") == ["a", "b", "c"])
    }

    @Test func overlappingFoldersAreRefused() async throws {
        try await fixture.put("sub/", on: .left)
        let inner = try Location(fixture.leftDisk, fixture.leftRoot.appending("sub"))
        await #expect(throws: CompareError.self) {
            try await FolderComparer().compare(fixture.left, inner)
        }
    }

    @Test func unreadableRootThrowsAndUnreadableSubfolderIsAnEntry() async throws {
        try await fixture.putBoth("locked/a.txt", "x")
        try await fixture.putBoth("open/a.txt", "x")
        let locked = try fixture.rightRoot.appending("locked")
        let faulty = FaultyProvider(base: fixture.rightDisk, faults: [Fault(.list, path: locked)])
        let result = try await FolderComparer().compare(fixture.left, Location(faulty, fixture.rightRoot))
        guard case .error = result.statuses["locked"] else {
            Issue.record("expected an error entry, got \(String(describing: result.statuses["locked"]))")
            return
        }
        #expect(result.statuses["open/a.txt"] == .same)
        #expect(result.summary.errors == 1)

        let missing = try Location(fixture.rightDisk, VFSPath("/nowhere"))
        await #expect(throws: CompareError.self) {
            try await FolderComparer().compare(fixture.left, missing)
        }
    }

    @Test func cancellationMidCompareStopsTheWalk() async throws {
        try await fixture.putBoth("a.txt", "content")
        try await fixture.putBoth("b.txt", "content")
        let file = try fixture.rightRoot.appending("b.txt")
        // Reading b.txt on the right never finishes until cancelled.
        let faulty = FaultyProvider(base: fixture.rightDisk, faults: [Fault(.readChunk, path: file, effect: .hang)])
        let left = fixture.left
        let task = Task {
            try await FolderComparer(options: CompareOptions(mode: .content)).compare(
                left,
                Location(faulty, file.parent ?? .root)
            )
        }
        try await waitUntil { await faulty.callCount(.readChunk) >= 4 }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func progressIsReported() async throws {
        try await fixture.putBoth("a/b.txt", "x")
        let seen = Counter()
        _ = try await FolderComparer().compare(fixture.left, fixture.right) { progress in
            seen.set(progress)
        }
        #expect(seen.last?.folders == 2)
        #expect(seen.last?.entries == 2)
    }
}

/// Keeps the last progress value a callback saw.
final class Counter: Sendable {
    private let value = OSAllocatedUnfairLock<CompareProgress?>(initialState: nil)

    func set(_ progress: CompareProgress) {
        value.withLock { $0 = progress }
    }

    var last: CompareProgress? {
        value.withLock { $0 }
    }
}

/// Polls `condition` until it holds, so tests can cancel "mid-way" deterministically.
func waitUntil(timeout: Duration = .seconds(5), _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while await !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("condition not met in time")
            return
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}

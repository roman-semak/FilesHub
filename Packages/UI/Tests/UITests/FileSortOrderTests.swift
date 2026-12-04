import Core
import Foundation
import Testing
import UI

struct FileSortOrderTests {
    private func file(_ name: String, size: Int64? = nil, modified: TimeInterval? = nil) throws -> FileItem {
        try FileItem(
            path: VFSPath("/\(name)"),
            kind: .file,
            size: size,
            modified: modified.map(Date.init(timeIntervalSince1970:))
        )
    }

    private func folder(_ name: String) throws -> FileItem {
        try FileItem(path: VFSPath("/\(name)"), kind: .directory)
    }

    @Test func nameSortIsNaturalWithFoldersFirst() throws {
        let items = try [file("file10"), folder("b"), file("file2"), folder("A"), file("File1")]
        let names = FileSortOrder().sorted(items).map(\.name)
        #expect(names == ["A", "b", "File1", "file2", "file10"])
    }

    @Test func descendingNameKeepsFoldersFirst() throws {
        let items = try [file("a"), folder("z"), file("b"), folder("y")]
        let names = FileSortOrder(key: .name, ascending: false).sorted(items).map(\.name)
        #expect(names == ["z", "y", "b", "a"])
    }

    @Test func sizeSortBreaksTiesByNameAscending() throws {
        let items = try [file("c", size: 10), file("a", size: 10), file("b", size: 99), folder("dir")]
        let names = FileSortOrder(key: .size, ascending: false).sorted(items).map(\.name)
        #expect(names == ["dir", "b", "a", "c"])
    }

    @Test func modifiedSortWithoutFoldersFirst() throws {
        let items = try [file("new", modified: 300), folder("dir"), file("old", modified: 100)]
        let names = FileSortOrder(key: .modified, foldersFirst: false).sorted(items).map(\.name)
        #expect(names == ["dir", "old", "new"], "unknown dates sort as oldest")
    }

    @Test func orderIsDeterministicForCanonicallyEqualNames() throws {
        let nfc = try file("é")
        let nfd = try file("e\u{301}")
        #expect(FileSortOrder().sorted([nfc, nfd]) == FileSortOrder().sorted([nfd, nfc]))
    }
}

struct NavigationHistoryTests {
    @Test func backAndForward() throws {
        let a = try VFSPath("/a"), b = try VFSPath("/b"), cee = try VFSPath("/c")
        var history = NavigationHistory()
        history.visit(leaving: a) // a -> b
        history.visit(leaving: b) // b -> c
        #expect(history.goBack(from: cee) == b)
        #expect(history.goBack(from: b) == a)
        #expect(history.goBack(from: a) == nil)
        #expect(history.goForward(from: a) == b)
        history.visit(leaving: b) // a new branch clears forward
        #expect(!history.canGoForward)
    }

    @Test func historyIsBounded() {
        var history = NavigationHistory()
        for _ in 0 ..< 500 {
            history.visit(leaving: .root)
        }
        #expect(history.backStack.count == 100)
    }
}

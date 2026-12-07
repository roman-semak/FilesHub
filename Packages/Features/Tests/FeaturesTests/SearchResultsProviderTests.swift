import Core
import Foundation
import Testing
import VFS
import VFSContract
import VFSTestSupport
@testable import Features

/// The read-only virtual folder of search results, on the in-memory provider.
struct SearchResultsProviderTests {
    let memory = InMemoryProvider(batchSize: 2)

    /// /docs/a.txt  /docs/deep/b.txt  /other/c.md  (results are a.txt, b.txt and c.md)
    private func makeResults(batchSize: Int = 500) async throws -> SearchResultsProvider {
        for folder in ["/docs", "/docs/deep", "/other"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for (path, text) in [("/docs/a.txt", "alpha"), ("/docs/deep/b.txt", "bravo"), ("/other/c.md", "charlie")] {
            try await memory.writeAll(VFSPath(path), data: Data(text.utf8))
        }
        var items: [FileItem] = []
        for path in ["/docs/a.txt", "/docs/deep/b.txt", "/other/c.md"] {
            try await items.append(memory.stat(VFSPath(path)))
        }
        return SearchResultsProvider(backing: memory, items: items, batchSize: batchSize)
    }

    @Test func listsAFlatSnapshotWithRealPaths() async throws {
        let provider = try await makeResults(batchSize: 2)
        var batches: [[FileItem]] = []
        for try await batch in provider.list(.root) {
            batches.append(batch)
        }
        #expect(batches.map(\.count) == [2, 1], "listing is batched")
        let items = batches.flatMap(\.self)
        #expect(items.map(\.name) == ["a.txt", "b.txt", "c.md"], "rows show the file name")
        #expect(try items.map(\.path) == ["/docs/a.txt", "/docs/deep/b.txt", "/other/c.md"].map(VFSPath.init))
        #expect(try items[1].path.parent == VFSPath("/docs/deep"), "the parent folder is the real one")
    }

    @Test func resultsMapBackToTheSearchedProvider() async throws {
        let provider = try await makeResults()
        #expect(provider.backing.id == memory.id)
        #expect(provider.id != memory.id, "a results pane is its own location")
        let item = try #require(provider.items.first)
        // The same path works on the backing file system and through the folder.
        #expect(try await provider.backing.stat(item.path) == memory.stat(item.path))
        #expect(try await provider.readAll(item.path) == Data("alpha".utf8))
        #expect(try await provider.readAll(item.path, range: 1 ..< 3) == Data("lp".utf8))
    }

    @Test func duplicatesAreDroppedOnce() async throws {
        let provider = try await makeResults()
        let doubled = SearchResultsProvider(backing: memory, items: provider.items + provider.items)
        #expect(doubled.items.count == 3)
    }

    @Test func writesAreRefusedAndNothingChanges() async throws {
        let provider = try await makeResults()
        #expect(provider.capabilities.isDisjoint(with: [.write, .move, .delete, .makeDirectory, .trash, .nativeCopy]))
        let target = try VFSPath("/docs/new.txt")
        await #expect(throws: VFSError.self) { try await provider.writeAll(target, data: Data("x".utf8)) }
        await #expect(throws: VFSError.self) { try await provider.makeDirectory(VFSPath("/docs/folder")) }
        await #expect(throws: VFSError.self) { try await provider.move(VFSPath("/docs/a.txt"), to: target) }
        await #expect(throws: VFSError.self) { try await provider.delete(VFSPath("/docs/a.txt"), recursive: false) }
        #expect(provider.watch(.root) == nil)
        // The real file system is untouched.
        #expect(try await memory.listAll(VFSPath("/docs")).map(\.name).sorted() == ["a.txt", "deep"])
        #expect(try await memory.readAll(VFSPath("/docs/a.txt")) == Data("alpha".utf8))
    }

    @Test func refusalSaysWhichOperationIsNotSupported() async throws {
        let provider = try await makeResults()
        do {
            try await provider.delete(VFSPath("/docs/a.txt"), recursive: true)
            Issue.record("expected an error")
        } catch let VFSError.unsupported(operation) {
            #expect(!operation.isEmpty)
        }
    }

    @Test func firstListingIsTheSnapshotAndLaterOnesDropVanishedResults() async throws {
        let provider = try await makeResults()
        try await memory.delete(VFSPath("/docs/a.txt"), recursive: false)
        // The first listing is what the search found, even though a file has since gone ...
        #expect(try await provider.listAll(.root).count == 3)
        // ... a re-list checks the files, drops the missing one, and keeps it dropped.
        #expect(try await provider.listAll(.root).map(\.name) == ["b.txt", "c.md"])
        #expect(provider.items.map(\.name) == ["b.txt", "c.md"])
        await #expect(throws: VFSError.self) { try await provider.stat(VFSPath("/docs/a.txt")) }
    }

    @Test func relistRefreshesMetadata() async throws {
        let provider = try await makeResults()
        _ = try await provider.listAll(.root)
        try await memory.writeAll(
            VFSPath("/other/c.md"),
            data: Data("a much longer text".utf8),
            options: .init(overwrite: true)
        )
        let items = try await provider.listAll(.root)
        #expect(items.first { $0.name == "c.md" }?.size == 18)
    }

    @Test func otherErrorsKeepTheResult() async throws {
        _ = try await makeResults()
        let file = try VFSPath("/docs/a.txt")
        let faulty = FaultyProvider(
            base: memory,
            faults: [Fault(.stat, path: file, effect: .fail(.permissionDenied(file)))]
        )
        let provider = try await SearchResultsProvider(backing: faulty, items: [memory.stat(file)])
        _ = try await provider.listAll(.root)
        #expect(try await provider.listAll(.root).count == 1, "an unreadable result stays listed")
    }

    @Test func folderResultsListTheirRealChildren() async throws {
        let provider = try await makeResults()
        let deep = try VFSPath("/docs/deep")
        #expect(try await provider.listAll(deep).map(\.name) == ["b.txt"])
        #expect(try await provider.stat(deep).kind == .directory)
        #expect(try await provider.stat(.root).kind == .directory)
    }

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        let provider = try await makeResults()
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: .root)
        if !testCase.requiredCapabilities.subtracting(provider.capabilities).isEmpty {
            #expect(outcome != .passed, "write cases are skipped on a read-only provider")
        }
    }

    @Test func summaryNamesTheQuery() {
        let root = VFSPath.root
        #expect(SearchQuery(root: root).summary.isEmpty)
        #expect(SearchQuery(root: root, name: NamePattern("*.swift", mode: .glob)).summary == "*.swift")
        let both = SearchQuery(root: root, name: NamePattern("a"), content: ContentPattern("needle"))
        #expect(both.summary == "a “needle”")
    }
}

import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// The traversal engine on the in-memory provider.
struct TraversalSearchTests {
    let memory = InMemoryProvider(batchSize: 3, chunkSize: 5)
    let root: VFSPath

    /// /root
    ///   a.txt "hello world"      b.swift "let needle = 1"   .hidden.txt "needle"
    ///   docs/ readme.md "Needle in docs"   docs/deep/notes.txt "needle deep"
    ///   node_modules/lib.swift "needle"   .git/config "needle"   bin.dat (binary with needle)
    init() async throws {
        root = try VFSPath("/root")
        for folder in ["/root", "/root/docs", "/root/docs/deep", "/root/node_modules", "/root/.git"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        let files: [(String, String)] = [
            ("/root/a.txt", "hello world"),
            ("/root/b.swift", "let needle = 1"),
            ("/root/.hidden.txt", "needle"),
            ("/root/docs/readme.md", "intro\nNeedle in docs"),
            ("/root/docs/deep/notes.txt", "needle deep"),
            ("/root/node_modules/lib.swift", "needle"),
            ("/root/.git/config", "needle"),
        ]
        for (path, text) in files {
            try await memory.writeAll(VFSPath(path), data: Data(text.utf8))
        }
        var binary = Data("needle".utf8)
        binary.append(contentsOf: [0, 1, 2])
        try await memory.writeAll(VFSPath("/root/bin.dat"), data: binary)
    }

    private func names(
        _ query: SearchQuery, engine: TraversalSearchEngine = TraversalSearchEngine(),
        on provider: (any FileSystemProvider)? = nil
    ) async throws -> Set<String> {
        var result: Set<String> = []
        for try await batch in engine.search(query, in: provider ?? memory) {
            result.formUnion(batch.map { $0.item.path.string.replacingOccurrences(of: "/root/", with: "") })
        }
        return result
    }

    @Test func emptyQueryListsEverythingVisible() async throws {
        let found = try await names(SearchQuery(root: root))
        #expect(found == [
            "a.txt", "b.swift", "bin.dat", "docs", "docs/readme.md", "docs/deep", "docs/deep/notes.txt",
            "node_modules", "node_modules/lib.swift",
        ])
    }

    @Test func nameGlobAcrossLevels() async throws {
        let query = SearchQuery(root: root, name: NamePattern("*.swift;*.md", mode: .glob))
        #expect(try await names(query) == ["b.swift", "docs/readme.md", "node_modules/lib.swift"])
    }

    @Test func hiddenAndExclusions() async throws {
        var filters = SearchFilters(kind: .files, includesHidden: true, excludedNames: ["NODE_modules", "*.dat"])
        let query = SearchQuery(root: root, filters: filters)
        #expect(try await names(query) == [
            "a.txt", "b.swift", ".hidden.txt", ".git/config", "docs/readme.md", "docs/deep/notes.txt",
        ])
        filters.includesHidden = false
        let visible = SearchQuery(root: root, filters: filters)
        #expect(try await names(visible) == ["a.txt", "b.swift", "docs/readme.md", "docs/deep/notes.txt"])
    }

    @Test func maxDepthAndKind() async throws {
        let depthOne = SearchQuery(root: root, filters: SearchFilters(kind: .folders, maxDepth: 1))
        #expect(try await names(depthOne) == ["docs", "node_modules"])
        let depthTwo = SearchQuery(
            root: root,
            name: NamePattern("*.*", mode: .glob),
            filters: SearchFilters(kind: .files, maxDepth: 2)
        )
        #expect(try await names(depthTwo) == [
            "a.txt", "b.swift", "bin.dat", "docs/readme.md", "node_modules/lib.swift",
        ])
    }

    @Test func sizeAndDateFilters() async throws {
        let small = SearchQuery(root: root, filters: SearchFilters(minSize: 1, maxSize: 7))
        #expect(try await names(small) == ["node_modules/lib.swift"])
        let old = SearchQuery(root: root, filters: SearchFilters(modifiedBefore: .distantPast))
        #expect(try await names(old).isEmpty)
        let recent = SearchQuery(root: root, filters: SearchFilters(kind: .files, modifiedAfter: .now - 3600))
        #expect(try await names(recent).count == 6)
    }

    @Test func contentSearchSkipsBinaryAndReportsTheLine() async throws {
        let query = SearchQuery(root: root, content: ContentPattern("needle"))
        var hits: [SearchHit] = []
        for try await batch in TraversalSearchEngine().search(query, in: memory) {
            hits += batch
        }
        let byName = Dictionary(uniqueKeysWithValues: hits.map { ($0.item.name, $0.content) })
        #expect(Set(byName.keys) == ["b.swift", "readme.md", "notes.txt", "lib.swift"])
        #expect(byName["readme.md"] == ContentMatch(lineNumber: 2, preview: "Needle in docs"))
    }

    @Test func contentSearchHonoursTheSizeLimitAndName() async throws {
        let limited = SearchQuery(
            root: root,
            content: ContentPattern("needle"),
            filters: SearchFilters(maxContentFileSize: 8)
        )
        #expect(try await names(limited) == ["node_modules/lib.swift"])
        let named = SearchQuery(
            root: root,
            name: NamePattern("*.swift", mode: .glob),
            content: ContentPattern("NEEDLE", isCaseSensitive: true)
        )
        #expect(try await names(named).isEmpty)
    }

    @Test func invalidPatternFailsTheSearch() async {
        let query = SearchQuery(root: root, content: ContentPattern("[", isRegex: true))
        await #expect(throws: SearchError.self) { try await names(query) }
    }

    @Test func missingRootFailsButLockedSubfolderIsSkipped() async throws {
        await #expect(throws: VFSError.self) { try await names(SearchQuery(root: VFSPath("/nope"))) }
        let faulty = try FaultyProvider(base: memory, faults: [
            Fault(.list, path: VFSPath("/root/docs"), effect: .fail(.permissionDenied(VFSPath("/root/docs")))),
        ])
        let found = try await names(SearchQuery(root: root, name: NamePattern("*.swift", mode: .glob)), on: faulty)
        #expect(found == ["b.swift", "node_modules/lib.swift"])
    }

    @Test func streamsInBatchesBreadthFirst() async throws {
        let engine = TraversalSearchEngine(
            listingConcurrency: 1,
            readConcurrency: 1,
            batchSize: 1,
            flushInterval: .zero
        )
        var batches: [[SearchHit]] = []
        for try await batch in engine.search(SearchQuery(root: root), in: memory) {
            batches.append(batch)
        }
        #expect(batches.count > 1)
        let depths = batches.flatMap(\.self).map(\.item.path.components.count)
        #expect(depths == depths.sorted())
    }

    @Test func cancellationStopsTheWalk() async throws {
        // The listing of /root/docs is held, so the walk is certainly mid-way when it is cancelled.
        // Waiting on the gate instead of sleeping keeps this independent of how fast the machine is.
        let gate = FaultGate()
        let faulty = try FaultyProvider(
            base: memory,
            faults: [Fault(.list, path: VFSPath("/root/docs"), effect: .hold(gate))]
        )
        let engine = TraversalSearchEngine(listingConcurrency: 1, batchSize: 1, flushInterval: .zero)
        let stream = engine.search(SearchQuery(root: root), in: faulty)
        let consumer = Task {
            var count = 0
            for try await batch in stream {
                count += batch.count
            }
            return count
        }
        try await waitUntil { await gate.isReached }
        consumer.cancel()
        let result = await consumer.result
        // The cancel reaches the listing itself, not just the consumer.
        try await waitUntil { await gate.isCancelled }
        let listed = await faulty.callCount(.list)
        await gate.open()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await faulty.callCount(.list) == listed)
        if case let .success(count) = result {
            #expect(count < 9)
        }
    }
}

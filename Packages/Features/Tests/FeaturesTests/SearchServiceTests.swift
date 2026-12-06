import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// Engine choice and Spotlight's fallback decisions. Real Spotlight results are not tested: a fresh
/// temp folder is indexed asynchronously (or not at all on CI), so such a test would be flaky.
struct SearchServiceTests {
    let local = InMemoryProvider(id: ProviderID("local"))
    let server = InMemoryProvider(id: ProviderID("server"))

    init() async throws {
        try await local.makeDirectory(VFSPath("/root"))
        try await local.writeAll(VFSPath("/root/a.swift"), data: Data("needle".utf8))
        try await server.makeDirectory(VFSPath("/root"))
    }

    private func spotlight(indexed: Bool) -> SpotlightSearchEngine {
        SpotlightSearchEngine(
            providerID: ProviderID("local"),
            fileURL: { URL(fileURLWithPath: $0.string) },
            path: { try? VFSPath($0.path) },
            isIndexed: { _ in indexed }
        )
    }

    private func query(
        _ name: NamePattern? = NamePattern("a"), content: ContentPattern? = nil,
        filters: SearchFilters = SearchFilters(), allowsIndex: Bool = true
    ) throws -> SearchQuery {
        try SearchQuery(
            root: VFSPath("/root"),
            name: name,
            content: content,
            filters: filters,
            allowsIndex: allowsIndex
        )
    }

    @Test func fallbackReasons() throws {
        #expect(try SpotlightCriteria.fallbackReason(for: query()) == nil)
        #expect(try SpotlightCriteria.fallbackReason(for: query(allowsIndex: false)) == .turnedOff)
        #expect(try SpotlightCriteria.fallbackReason(for: query(nil)) == .noPattern)
        #expect(try SpotlightCriteria.fallbackReason(for: query(NamePattern(""))) == .noPattern)
        #expect(try SpotlightCriteria.fallbackReason(for: query(NamePattern("a.*", mode: .regex))) == .regexName)
        #expect(try SpotlightCriteria.fallbackReason(for: query(NamePattern("[ab].txt", mode: .glob)))
            == .characterClass)
        #expect(try SpotlightCriteria.fallbackReason(for: query(nil, content: ContentPattern("x", isRegex: true)))
            == .regexContent)
        #expect(try SpotlightCriteria.fallbackReason(for: query(filters: SearchFilters(includesHidden: true)))
            == .hiddenFiles)
        #expect(try SpotlightCriteria.fallbackReason(for: query(nil, content: ContentPattern("x"))) == nil)
    }

    @Test func notIndexedVolumeFallsBack() async throws {
        #expect(try await spotlight(indexed: false).unavailability(for: query()) == .notIndexed)
        #expect(try await spotlight(indexed: true).unavailability(for: query()) == nil)
    }

    @Test func serviceChoosesTheEngine() async throws {
        let indexed = SearchService(index: spotlight(indexed: true))
        #expect(try await indexed.start(query(), in: local).engine == .spotlight)

        let notIndexed = SearchService(index: spotlight(indexed: false))
        let run = try await notIndexed.start(query(), in: local)
        #expect(run.engine == .traversal)
        #expect(run.fallback == .notIndexed)
        var found: [String] = []
        for try await batch in run.hits {
            found += batch.map(\.item.name)
        }
        #expect(found == ["a.swift"])

        let remote = try await indexed.start(query(), in: server)
        #expect(remote.engine == .traversal)
        #expect(remote.fallback == nil)
        #expect(try await SearchService().start(query(), in: local).engine == .traversal)
    }

    @Test func predicateEscapesUserText() throws {
        let substring = try SpotlightCriteria(query(NamePattern("a*b?")))
        #expect(substring.nameLikes == ["*a\\*b\\?*"])
        let glob = try SpotlightCriteria(query(NamePattern("*.md;*.txt", mode: .glob), content: ContentPattern("hi")))
        #expect(glob.nameLikes == ["*.md", "*.txt"])
        #expect(glob.contentLike == "*hi*")
        let format = glob.makePredicate().predicateFormat
        #expect(format.contains("kMDItemFSName LIKE[c] \"*.md\""))
        #expect(format.contains("kMDItemTextContent LIKE[c] \"*hi*\""))
    }

    @Test func indexedResultsAreCheckedAgainstThePlan() throws {
        let plan = try SearchPlan(query(
            NamePattern("*.swift", mode: .glob),
            filters: SearchFilters(maxDepth: 2, excludedNames: ["build"])
        ))
        func accepts(_ path: String) throws -> Bool {
            try plan.acceptsIndexed(FileItem(path: VFSPath(path), kind: .file, size: 1))
        }
        #expect(try accepts("/root/a.swift"))
        #expect(try accepts("/root/src/a.swift"))
        #expect(try !accepts("/root/src/x/a.swift")) // too deep
        #expect(try !accepts("/root/build/a.swift")) // excluded ancestor
        #expect(try !accepts("/root/.cache/a.swift")) // hidden ancestor
        #expect(try !accepts("/other/a.swift")) // outside the root
        #expect(try !accepts("/root/a.txt")) // name
    }
}

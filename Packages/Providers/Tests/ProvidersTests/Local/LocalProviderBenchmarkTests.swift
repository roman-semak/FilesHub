import Core
import Foundation
import Providers
import Testing
import VFS

/// Performance budget from CLAUDE.md: open a 100k-entry folder with first rows in < 300 ms and the
/// full list in < 2 s. Opt-in because creating 100k files takes several seconds:
/// `DUALPANE_BENCH=1 swift test --package-path Packages/Providers --filter Benchmark`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DUALPANE_BENCH"] == "1"))
struct LocalProviderBenchmarkTests {
    @Test func list100kEntriesWithinBudget() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let count = 100_000
        for index in 0 ..< count {
            let fd = open("\(temp.url.path)/file-\(index).txt", O_WRONLY | O_CREAT | O_EXCL, 0o644)
            try #require(fd >= 0)
            close(fd)
        }

        let provider = LocalProvider()
        let clock = ContinuousClock()
        let start = clock.now
        var firstBatch: Duration?
        var total = 0
        for try await batch in provider.list(temp.path) {
            if firstBatch == nil {
                firstBatch = clock.now - start
            }
            total += batch.count
        }
        let full = clock.now - start

        print("LocalProvider.list 100k: first batch \(firstBatch ?? .zero), full \(full)")
        #expect(total == count)
        #expect(try #require(firstBatch) < .milliseconds(300))
        #expect(full < .seconds(2))
    }
}

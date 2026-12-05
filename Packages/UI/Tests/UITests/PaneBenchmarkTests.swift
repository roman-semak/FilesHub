import Core
import Foundation
import Testing
import VFS
@testable import UI

/// Performance budget from CLAUDE.md, measured through the whole pane pipeline (list → sort → diff →
/// publish): first rows < 300 ms, full folder < 2 s for 100k entries.
/// `DUALPANE_BENCH=1 swift test --package-path Packages/UI -c release --filter Benchmark`
@MainActor
// Serialized: the name comparator takes a process-wide lock, so parallel runs would skew timings.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DUALPANE_BENCH"] == "1"))
struct PaneBenchmarkTests {
    /// Batches arrive instantly (best case: one full sort).
    @Test func instantListing() async throws {
        try await measure(batchDelay: nil, label: "instant")
    }

    /// Batches arrive at about LocalProvider's measured speed (100k in ~0.35 s), so interim
    /// publishes happen while the folder is still loading.
    @Test func streamingListing() async throws {
        try await measure(batchDelay: .microseconds(1750), label: "streaming")
    }

    private func measure(batchDelay: Duration?, label: String) async throws {
        let count = 100_000
        let folder = try VFSPath("/big")
        let provider = ScriptedProvider(batchSize: 500, batchDelay: batchDelay)
        try await provider.base.makeDirectory(folder)
        for index in 0 ..< count {
            // Mixed names so the natural-order comparator does real work.
            try await provider.base.writeAll(folder.appending("Report \(index % 977) – v\(index).txt"), data: Data())
        }

        let model = PaneViewModel(provider: provider, path: folder)
        let clock = ContinuousClock()
        let start = clock.now
        model.start()
        var firstRows: Duration?
        while model.isLoading || model.snapshot.rows.count < count {
            if firstRows == nil, !model.snapshot.rows.isEmpty {
                firstRows = clock.now - start
            }
            try await Task.sleep(for: .milliseconds(1))
            if clock.now - start > .seconds(10) {
                break
            }
        }
        let full = clock.now - start

        print("Pane 100k \(label): first rows \(firstRows ?? .zero), full \(full), versions \(model.snapshot.version)")
        #expect(model.snapshot.rows.count == count)
        #expect(try #require(firstRows) < .milliseconds(300))
        #expect(full < .seconds(2))
    }
}

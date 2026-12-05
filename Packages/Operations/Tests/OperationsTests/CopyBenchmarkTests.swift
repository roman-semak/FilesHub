import Core
import Foundation
import Providers
import Testing
import VFS
@testable import Operations

/// Performance budget from CLAUDE.md: copying 10k small local files within 1.5× of Finder.
/// Finder can't be driven reliably from a test, so the reference is the fastest of
/// `FileManager.copyItem` and `ditto`, which use the same `copyfile`/clone machinery.
/// `DUALPANE_BENCH=1 swift test --package-path Packages/Operations -c release --filter Benchmark`
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DUALPANE_BENCH"] == "1"))
struct CopyBenchmarkTests {
    @Test func copyTenThousandSmallFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DualPaneBench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("src")
        try makeFiles(in: source, count: 10000)

        let clock = ContinuousClock()
        let fileManager = try clock.measure {
            try FileManager.default.copyItem(at: source, to: root.appendingPathComponent("fm"))
        }
        let ditto = try clock.measure {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = [source.path, root.appendingPathComponent("ditto").path]
            try process.run()
            process.waitUntilExit()
        }
        let destination = root.appendingPathComponent("engine")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let local = LocalProvider()
        let transfer = try Transfer(
            from: local, items: [VFSPath(source.path)], to: local, folder: VFSPath(destination.path)
        )
        let start = clock.now
        let result = await OperationRunner(.copy(transfer), resolver: ScriptedResolver()).run()
        let engine = clock.now - start

        let reference = min(fileManager, ditto)
        print("Copy 10k files: engine \(engine), FileManager \(fileManager), ditto \(ditto)")
        #expect(result.state.skippedCount == 0)
        let copied = try FileManager.default.contentsOfDirectory(atPath: destination.appendingPathComponent("src").path)
        #expect(copied.count == 10000)
        #expect(engine <= reference * 1.5, "engine \(engine) vs reference \(reference)")
    }

    private func makeFiles(in folder: URL, count: Int) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0 ..< count {
            let data = Data(repeating: UInt8(index % 251), count: 512 + index % 3584)
            try data.write(to: folder.appendingPathComponent("file-\(index).dat"))
        }
    }
}

import Core
import Foundation
import Providers
import Testing
import VFS
import VFSTestSupport
@testable import Operations

/// The engine on the real disk, in temp folders only (CLAUDE.md → data safety).
struct LocalRunnerTests {
    private func makeTemp() throws -> (URL, VFSPath) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DualPaneOps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return try (url, VFSPath(url.path))
    }

    @Test func cancelledLocalCopyLeavesNoPartialFiles() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider()
        var files: [String: String] = [:]
        for index in 0 ..< 30 {
            files["\(root)/src/f\(index).txt"] = String(repeating: "\(index)", count: 1000)
        }
        try await TestTree.make(files.merging(["\(root)/dst/": ""]) { $1 }, in: local)
        let faulty = FaultyProvider(base: local, faults: [Fault(.copy, after: 10, effect: .hang)])
        let transfer = try Transfer(
            from: faulty,
            items: [root.appending("src")],
            to: faulty,
            folder: root.appending("dst")
        )
        let task = Task { await OperationRunner(.copy(transfer), resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await faulty.callCount(.copy) > 10 }
        task.cancel()
        #expect(await task.value.state.isCancelled)

        let copied = try await TestTree.snapshot(root.appending("dst").appending("src"), in: local)
        #expect(copied.count == 10)
        #expect(!copied.keys.contains { $0.hasSuffix(".dpart") })
        for (name, content) in copied {
            #expect(files["\(root)/src/\(name)"] == content)
        }
    }

    @Test func localMoveAcrossVolumesFallsBackSafely() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider()
        try await TestTree.make(
            ["\(root)/src/dir/a.txt": "a", "\(root)/src/dir/sub/b.txt": "b", "\(root)/dst/": ""],
            in: local
        )
        // Pretend the rename crosses volumes, as it would between two disks.
        let sourceDir = try root.appending("src").appending("dir")
        let faulty = FaultyProvider(base: local, faults: [
            Fault(.move, path: sourceDir, effect: .fail(.crossDevice(from: .root, to: .root))),
        ])
        let transfer = try Transfer(from: faulty, items: [sourceDir], to: faulty, folder: root.appending("dst"))
        let result = try await OperationRunner(.move(transfer), resolver: ScriptedResolver()).run()
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(root, in: local) == [
            "src/": "", "dst/": "", "dst/dir/": "", "dst/dir/a.txt": "a", "dst/dir/sub/": "", "dst/dir/sub/b.txt": "b",
        ])
    }
}

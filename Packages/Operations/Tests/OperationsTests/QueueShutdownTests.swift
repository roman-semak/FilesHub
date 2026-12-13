import Core
import Foundation
import Providers
import Testing
import VFS
import VFSTestSupport
@testable import Operations

/// ``FileOperationQueue/shutDown()``, the step before the app quits. Real disk, temp folders only.
struct QueueShutdownTests {
    private func makeTemp() throws -> (URL, VFSPath) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DualPaneQuit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return try (url, VFSPath(url.path))
    }

    private func partialFiles(in url: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".dpart") }
    }

    /// A move across volumes, stopped while its first file is being copied: the half-written file
    /// is gone when `shutDown` returns, and every source is still there.
    @Test func shutDownMidMoveDiscardsHalfWrittenFilesAndKeepsTheSources() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider()
        let files = ["\(root)/src/dir/a.txt": "aaaa", "\(root)/src/dir/b.txt": "bbbb"]
        try await TestTree.make(files.merging(["\(root)/dst/": ""]) { $1 }, in: local)
        let sourceFolder = try root.appending("src").appending("dir")
        // No native copy, so data is streamed through a `.dpart` file; the read never ends.
        let faulty = FaultyProvider(
            base: local,
            faults: [
                Fault(.move, path: sourceFolder, effect: .fail(.crossDevice(from: .root, to: .root))),
                Fault(.readChunk, effect: .hang),
            ],
            hiding: [.nativeCopy]
        )
        let queue = FileOperationQueue(resolver: ScriptedResolver())
        let transfer = try Transfer(from: faulty, items: [sourceFolder], to: faulty, folder: root.appending("dst"))
        let id = await queue.enqueue(.move(transfer))
        try await TestTree.wait { (try? partialFiles(in: url).count) == 1 }

        await queue.shutDown()

        #expect(await queue.activeCount == 0)
        #expect(await queue.result(of: id).state.isCancelled)
        #expect(try partialFiles(in: url).isEmpty)
        #expect(try await TestTree.snapshot(root.appending("src"), in: local) == [
            "dir/": "", "dir/a.txt": "aaaa", "dir/b.txt": "bbbb",
        ])
        #expect(try await TestTree.snapshot(root.appending("dst"), in: local) == ["dir/": ""])
    }

    @Test func shutDownStopsRunningPausedAndWaitingOperationsAndStartsNothingAfter() async throws {
        let memory = InMemoryProvider()
        try await TestTree.make(["/a/": "", "/b/": "", "/c/": ""], in: memory)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.delete, effect: .hang)])
        let queue = FileOperationQueue(maxConcurrent: 2, resolver: ScriptedResolver())
        let running = try await queue.enqueue(.delete(faulty, [VFSPath("/a")]))
        let paused = try await queue.enqueue(.delete(faulty, [VFSPath("/b")]))
        let waiting = try await queue.enqueue(.delete(faulty, [VFSPath("/c")]))
        try await TestTree.wait { await faulty.callCount(.delete) == 2 }
        await queue.pause(paused)

        await queue.shutDown()

        for id in [running, paused, waiting] {
            #expect(await queue.result(of: id).state.isCancelled)
        }
        #expect(await queue.activeIDs.isEmpty)
        // E.g. the next step of an undo or of a plugin: it must not start.
        let late = try await queue.enqueue(.makeDirectory(Location(faulty, VFSPath("/late"))))
        #expect(await queue.result(of: late).state.isCancelled)
        #expect(await faulty.callCount(.makeDirectory) == 0)
        #expect(await faulty.callCount(.delete) == 2)
    }
}

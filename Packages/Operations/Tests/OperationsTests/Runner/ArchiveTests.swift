import Core
import Foundation
import Providers
import Testing
import VFS
import VFSTestSupport
@testable import Operations

/// Create Archive and copying out of archives, on the real disk in temp folders only.
struct ArchiveTests {
    private let service = LibArchiveService(localProviderID: ProviderID("local"))

    private func makeTemp() throws -> (URL, VFSPath) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DualPaneArc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return try (url, VFSPath(url.path))
    }

    private func makeSource(_ root: VFSPath, in local: LocalProvider) async throws {
        let big = String(repeating: "0123456789", count: 20000)
        try await TestTree.make([
            "\(root)/src/photos/2024/a.txt": "a",
            "\(root)/src/photos/empty/": "",
            "\(root)/src/Документи/звіт ü.txt": "звіт",
            "\(root)/src/big.txt": big,
            "\(root)/dst/": "",
        ], in: local)
    }

    private func job(
        _ provider: any FileSystemProvider,
        root: VFSPath,
        format: ArchiveFormat = .zip,
        name: String = "out.zip"
    ) throws -> ArchiveCreation {
        let src = try root.appending("src")
        return try ArchiveCreation(
            from: provider, items: [src.appending("photos"), src.appending("Документи"), src.appending("big.txt")],
            to: provider, target: root.appending("dst").appending(name), format: format, service: service
        )
    }

    @Test(arguments: ArchiveFormat.allCases)
    func createThenListRoundTrip(_ format: ArchiveFormat) async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider(chunkSize: 4096)
        try await makeSource(root, in: local)
        let name = "out.\(format.fileExtension)"
        let request = try OperationRequest.createArchive(job(local, root: root, format: format, name: name))
        let result = await OperationRunner(request, resolver: ScriptedResolver()).run()
        #expect(result.state.skippedCount == 0)
        let target = try root.appending("dst").appending(name)
        #expect(result.journal == [.created(target)])
        #expect(try await local.listAll(root.appending("dst")).map(\.name) == [name], "no .dpart left")

        let archive = try await ArchiveProvider.open(url: URL(fileURLWithPath: target.string))
        let snapshot = try await TestTree.snapshot(.root, in: archive)
        let normalized = Dictionary(uniqueKeysWithValues: snapshot.map {
            ($0.key.precomposedStringWithCanonicalMapping, $0.value)
        })
        #expect(normalized == [
            "photos/": "", "photos/2024/": "", "photos/2024/a.txt": "a", "photos/empty/": "",
            "Документи/": "", "Документи/звіт ü.txt": "звіт",
            "big.txt": String(repeating: "0123456789", count: 20000),
        ])
        #expect(UndoPlanner.inverse(of: request, journal: result.journal).map(\.kind) == [.trash])
    }

    @Test
    func cancelMidCreateLeavesNothing() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider(chunkSize: 1024)
        try await makeSource(root, in: local)
        let faulty = FaultyProvider(base: local, faults: [Fault(.readChunk, after: 20, effect: .hang)])
        let request = try OperationRequest.createArchive(job(faulty, root: root))
        let task = Task { await OperationRunner(request, resolver: ScriptedResolver()).run() }
        try await TestTree.wait { await faulty.callCount(.readChunk) > 20 }
        task.cancel()
        let result = await task.value
        #expect(result.state.isCancelled)
        #expect(result.journal.isEmpty)
        #expect(try await local.listAll(root.appending("dst")).isEmpty, "no archive and no .dpart")
    }

    @Test
    func errorMidCreateLeavesNothing() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider(chunkSize: 1024)
        try await makeSource(root, in: local)
        let faulty = FaultyProvider(base: local, faults: [Fault(.readChunk, after: 30)])
        let resolver = ScriptedResolver(failures: [FailureDecision(.skip)])
        let result = try await OperationRunner(.createArchive(job(faulty, root: root)), resolver: resolver).run()
        #expect(result.state.skippedCount == 1, "the archive as a whole is skipped")
        #expect(await resolver.failures.count == 1)
        #expect(try await local.listAll(root.appending("dst")).isEmpty)
    }

    @Test
    func existingArchiveIsNeverOverwrittenWithoutAnswer() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider()
        try await makeSource(root, in: local)
        let existing = try root.appending("dst").appending("out.zip")
        try await local.writeAll(existing, data: Data("keep me".utf8))

        let skip = try await OperationRunner(
            .createArchive(job(local, root: root)),
            policy: .skip,
            resolver: ScriptedResolver()
        ).run()
        #expect(skip.state.skippedCount == 1)
        #expect(try await local.readAll(existing) == Data("keep me".utf8))

        let keepBoth = ScriptedResolver(conflicts: [ConflictDecision(.keepBoth)])
        let result = try await OperationRunner(.createArchive(job(local, root: root)), resolver: keepBoth).run()
        #expect(try result.journal == [.created(root.appending("dst").appending("out 2.zip"))])
        #expect(try await local.readAll(existing) == Data("keep me".utf8))
    }

    @Test
    func copiesOutOfArchiveWithNormalCopy() async throws {
        let (url, root) = try makeTemp()
        defer { try? FileManager.default.removeItem(at: url) }
        let local = LocalProvider()
        try await makeSource(root, in: local)
        _ = try await OperationRunner(.createArchive(job(local, root: root)), resolver: ScriptedResolver()).run()
        let archive = try await ArchiveProvider.open(url: URL(fileURLWithPath: root.string + "/dst/out.zip"))
        let transfer = try Transfer(
            from: archive, items: [VFSPath("/photos")], to: local, folder: root.appending("dst")
        )
        let result = await OperationRunner(.copy(transfer), resolver: ScriptedResolver()).run()
        #expect(result.state.skippedCount == 0)
        #expect(try await TestTree.snapshot(root.appending("dst").appending("photos"), in: local) == [
            "2024/": "", "2024/a.txt": "a", "empty/": "",
        ])
    }
}

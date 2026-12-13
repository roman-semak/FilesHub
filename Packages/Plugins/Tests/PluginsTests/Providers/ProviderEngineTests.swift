import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Plugins

/// Records item failures and stops on them (and on any conflict), like a user pressing Stop.
private actor StoppingResolver: ConflictResolver {
    private(set) var failures = 0

    func resolve(_: Conflict) -> ConflictDecision {
        ConflictDecision(.stop)
    }

    func resolve(_: ItemFailure) -> FailureDecision {
        failures += 1
        return FailureDecision(.stop)
    }
}

/// Copies to and from a plugin's file system through the real operation engine, with the plugin
/// failing or the user cancelling mid-way: the operation must fail (never report success) and
/// leave no partial file behind (ADR 0019).
struct ProviderEngineTests {
    private let local = InMemoryProvider(chunkSize: 16 * 1024)
    private static let payload = Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    private let resolver = StoppingResolver()

    private func run(_ request: OperationRequest, cancelAfter delay: Duration? = nil) async -> OperationResult {
        let queue = FileOperationQueue(maxConcurrent: 1, resolver: resolver)
        let id = await queue.enqueue(request)
        if let delay {
            try? await Task.sleep(for: delay)
            await queue.cancel(id)
        }
        return await queue.result(of: id)
    }

    /// The plugin's failure reached the user (the error dialog), and the operation did not succeed.
    private func failed(_ result: OperationResult) async -> Bool {
        guard await resolver.failures == 1 else { return false }
        switch result.state {
        case .failed, .cancelled: return true
        default: return false
        }
    }

    @Test func copyOutOfThePluginSurvivesAFailedRead() async throws {
        let api = FakeFilesAPI()
        try await api.files.writeAll(VFSPath("/big.bin"), data: Self.payload)
        try await local.makeDirectory(VFSPath("/dest"))
        let reads = Counter()
        await api.intercept { request in
            guard request.url.path() == "/v1/content" else { return nil }
            return await reads.next() == 2 ? FakeFilesAPI.error(500, "boom") : nil
        }
        let (provider, _) = try await ProviderFixture.example(api: api)
        let result = try await run(.copy(Transfer(
            from: provider, items: [VFSPath("/big.bin")], to: local, folder: VFSPath("/dest")
        )))
        #expect(await failed(result), "a failed plugin call must fail the copy, got \(result.state)")
        #expect(try await local.listAll(VFSPath("/dest")).isEmpty, "no partial or temp file is left")
    }

    @Test func copyIntoThePluginSurvivesAFailedChunk() async throws {
        let api = FakeFilesAPI()
        try await local.writeAll(VFSPath("/big.bin"), data: Self.payload)
        let chunks = Counter()
        await api.intercept { request in
            guard request.method == "PUT" else { return nil }
            return await chunks.next() == 3 ? FakeFilesAPI.error(500, "boom") : nil
        }
        let (provider, _) = try await ProviderFixture.example(api: api)
        let result = try await run(.copy(Transfer(
            from: local,
            items: [VFSPath("/big.bin")],
            to: provider,
            folder: .root
        )))
        #expect(await failed(result), "got \(result.state)")
        #expect(try await api.files.listAll(.root).isEmpty, "nothing appears under the real name")
        #expect(await api.stagedUploads == 0, "the upload was aborted")
    }

    @Test func aFailedCommitPublishesNothing() async throws {
        let api = FakeFilesAPI()
        try await local.writeAll(VFSPath("/f.bin"), data: Self.payload)
        await api.intercept { request in
            request.url.path().hasSuffix("/commit") ? FakeFilesAPI.error(500, "boom") : nil
        }
        let (provider, _) = try await ProviderFixture.example(api: api)
        let result = try await run(.copy(Transfer(
            from: local,
            items: [VFSPath("/f.bin")],
            to: provider,
            folder: .root
        )))
        #expect(await failed(result), "got \(result.state)")
        #expect(try await api.files.listAll(.root).isEmpty)
        #expect(await api.stagedUploads == 0)
        #expect(await api.requests.contains { $0.method == "DELETE" }, "abortWrite was sent")
    }

    @Test func cancellingACopyIntoThePluginAbortsTheUpload() async throws {
        let api = FakeFilesAPI()
        try await local.writeAll(VFSPath("/f.bin"), data: Self.payload)
        await api.intercept { request in
            if request.method == "PUT" {
                try? await Task.sleep(for: .milliseconds(100))
            }
            return nil
        }
        let (provider, _) = try await ProviderFixture.example(api: api)
        let request = try OperationRequest.copy(Transfer(
            from: local,
            items: [VFSPath("/f.bin")],
            to: provider,
            folder: .root
        ))
        let result = await run(request, cancelAfter: .milliseconds(250))
        let cancelled = ContinuousClock.now
        guard case .cancelled = result.state else {
            Issue.record("expected cancelled, got \(result.state)")
            return
        }
        #expect(try await api.files.listAll(.root).isEmpty)
        // The abort runs in its own task; give it a moment to reach the server.
        while await api.stagedUploads > 0, ContinuousClock.now - cancelled < .seconds(2) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await api.stagedUploads == 0)
    }

    @Test func aRoundTripThroughTheEngineKeepsTheBytes() async throws {
        let api = FakeFilesAPI()
        try await local.writeAll(VFSPath("/f.bin"), data: Self.payload)
        try await local.makeDirectory(VFSPath("/back"))
        let (provider, _) = try await ProviderFixture.example(api: api)
        let upload = try await run(.copy(Transfer(
            from: local,
            items: [VFSPath("/f.bin")],
            to: provider,
            folder: .root
        )))
        let download = try await run(.copy(Transfer(
            from: provider, items: [VFSPath("/f.bin")], to: local, folder: VFSPath("/back")
        )))
        guard case .completed = upload.state, case .completed = download.state else {
            Issue.record("expected both copies to complete: \(upload.state), \(download.state)")
            return
        }
        #expect(try await local.readAll(VFSPath("/back/f.bin")) == Self.payload)
    }

    @Test func pluginLocationsHaveNoTrash() async throws {
        let (provider, _) = try await ProviderFixture.example(api: FakeFilesAPI())
        let targets = PluginTargets(
            active: .init(provider: provider, folder: .root),
            other: .init(provider: local, folder: .root)
        )
        // A plugin's "Move to Trash" is refused, never turned into its permanent delete.
        #expect(throws: PluginError.self) {
            try PluginOperationPlanner.requests(for: [.trash(items: ["/x"])], targets: targets)
        }
    }
}

/// Counts calls across tasks.
private actor Counter {
    private var value = 0

    func next() -> Int {
        value += 1
        return value
    }
}

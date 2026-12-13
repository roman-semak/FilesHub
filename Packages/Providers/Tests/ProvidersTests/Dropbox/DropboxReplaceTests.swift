import ConnectionsTestSupport
import Core
import Foundation
import os
import Testing
import VFS
@testable import Providers

/// Overwriting with `copy_v2`: copy to `.<name>.dpart`, delete the old file, rename. Nothing may
/// stay under the temp name, and the new copy is never dropped once the old file is gone.
struct DropboxReplaceTests {
    private let setup = DropboxSetup()

    private func seed() async throws -> DropboxProvider {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        return provider
    }

    private func overwrite(_ provider: DropboxProvider) async throws {
        try await provider.copy(
            VFSPath("/src.txt"), to: VFSPath("/dst.txt"), options: WriteOptions(overwrite: true)
        ) { _ in }
    }

    /// Copies in a task that the change `arm` receives can cancel from inside a request.
    private func overwriteCancelling(
        _ provider: DropboxProvider, arm: (@escaping @Sendable () -> StubResponse?) -> Void
    ) async {
        let running = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
        arm {
            running.withLock { $0?.cancel() }
            return nil
        }
        let (start, signal) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for await _ in start {
                break
            }
            try await overwrite(provider)
        }
        running.withLock { $0 = task }
        signal.yield()
        _ = await task.result
    }

    @Test func aCancelWhileTheOldFileIsDeletedStillPutsTheNewOneInPlace() async throws {
        let provider = try await seed()
        // The first delete clears a leftover `.dpart`; the second is the old file's.
        await overwriteCancelling(provider) { setup.fake.afterNext("files/delete_v2", { nil }, $0) }
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(!setup.fake.exists("/.dst.txt.dpart"))
    }

    @Test func aLostReplyToTheDeleteStillPutsTheNewFileInPlace() async throws {
        let provider = try await seed()
        setup.fake.afterNext("files/delete_v2", { nil }, { StubResponse(status: 500) })
        try await overwrite(provider)
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(!setup.fake.exists("/.dst.txt.dpart"))
    }

    @Test func aCancelWhileCopyingKeepsTheOldFileAndNoTempFile() async throws {
        let provider = try await seed()
        await overwriteCancelling(provider) { setup.fake.afterNext("files/copy_v2", $0) }
        #expect(setup.fake.content("/dst.txt") == Data("old".utf8))
        #expect(!setup.fake.exists("/.dst.txt.dpart"))
    }
}

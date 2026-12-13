import Core
import Foundation
import os
import Testing
import VFS
@testable import Providers

/// Overwriting with `files.copy`: copy to `.<name>.dpart`, delete the old file, rename. Nothing may
/// stay under the temp name, and the new copy is never dropped once the old file is gone.
struct GoogleDriveReplaceTests {
    private let setup = GoogleDriveSetup()

    private func seed() async throws -> GoogleDriveProvider {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        return provider
    }

    private func overwrite(_ provider: GoogleDriveProvider) async throws {
        try await provider.copy(
            VFSPath("/src.txt"), to: VFSPath("/dst.txt"), options: WriteOptions(overwrite: true)
        ) { _ in }
    }

    private func overwriteCancelling(_ provider: GoogleDriveProvider, during route: String) async {
        let running = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
        setup.fake.afterNext(route) { _ in running.withLock { $0?.cancel() } }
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
        await overwriteCancelling(provider, during: "files.delete")
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(setup.fake.names(in: "/") == ["dst.txt", "src.txt"])
    }

    @Test func aLostReplyToTheDeleteStillPutsTheNewFileInPlace() async throws {
        let provider = try await seed()
        setup.fake.loseReplyOfNext("files.delete")
        try await overwrite(provider)
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(setup.fake.names(in: "/") == ["dst.txt", "src.txt"])
    }

    @Test func aCancelWhileCopyingKeepsTheOldFileAndNoTempFile() async throws {
        let provider = try await seed()
        await overwriteCancelling(provider, during: "files.copy")
        #expect(setup.fake.content("/dst.txt") == Data("old".utf8))
        #expect(setup.fake.names(in: "/") == ["dst.txt", "src.txt"])
    }
}

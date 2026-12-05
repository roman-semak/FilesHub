import ConnectionsTestSupport
import Core
import Foundation
import os
import Testing
import VFS
@testable import Providers

/// Resumable uploads: chunking, overwriting, and what is left after failures.
struct GoogleDriveUploadTests {
    private let setup = GoogleDriveSetup()

    private func path(_ string: String) throws -> VFSPath {
        try VFSPath(string)
    }

    @Test func fileGoesUpInChunksAndAppearsOnlyAtTheEnd() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        let writer = try await provider.write(path("/big.bin"), options: WriteOptions())
        for piece in ["abc", "defgh", "ijklmnop", "q"] {
            try await writer.write(Data(piece.utf8))
            #expect(!setup.fake.exists("/big.bin"), "invisible until committed")
        }
        try await writer.commit()
        #expect(setup.fake.content("/big.bin") == Data("abcdefghijklmnopq".utf8))
        #expect(setup.fake.contentRanges == [
            "bytes 0-3/*", "bytes 4-7/*", "bytes 8-11/*", "bytes 12-15/*", "bytes 16-16/17",
        ])
        #expect(setup.fake.calls.first { $0.hasPrefix("upload") } == "upload.start")
        #expect(try await provider.readAll(path("/big.bin")) == Data("abcdefghijklmnopq".utf8))
    }

    @Test func emptyFileIsOneFinalRequest() async throws {
        let provider = try await setup.provider()
        try await provider.writeAll(path("/empty"), data: Data())
        #expect(setup.fake.content("/empty") == Data())
        #expect(setup.fake.contentRanges == ["bytes */0"])
        #expect(try await provider.stat(path("/empty")).size == 0)
    }

    @Test func overwriteKeepsTheIdAndSetsTheDate() async throws {
        let provider = try await setup.provider()
        let id = setup.fake.put("/f.txt", Data("old".utf8))
        let modified = Date(timeIntervalSince1970: 1_650_000_000)
        try await provider.writeAll(
            path("/f.txt"), data: Data("new content".utf8), options: WriteOptions(overwrite: true, modified: modified)
        )
        #expect(setup.fake.item(id: id)?.data == Data("new content".utf8))
        #expect(setup.fake.item(id: id)?.modified == modified)
        #expect(setup.fake.names(in: "/") == ["f.txt"])
        #expect(try await provider.stat(path("/f.txt")).modified == modified)
    }

    @Test func partlyStoredChunkIsSentAgainFromWhereDriveIs() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.confirmOnlyPartOfNextChunk(2)
        try await provider.writeAll(path("/f.bin"), data: Data("123456789".utf8))
        #expect(setup.fake.contentRanges == ["bytes 0-3/*", "bytes 2-5/*", "bytes 6-8/9"])
        #expect(setup.fake.content("/f.bin") == Data("123456789".utf8))
    }

    @Test func failedChunkLeavesNothingAndClosesTheWriter() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.failNext("upload.chunk", StubResponse(status: 500))
        let writer = try await provider.write(path("/f.bin"), options: WriteOptions())
        await #expect(throws: VFSError.self) { try await writer.write(Data("123456789".utf8)) }
        await expectVFSError("writerClosed") { try await writer.commit() }
        #expect(!setup.fake.exists("/f.bin"))
        #expect(setup.fake.openSessions == 0, "the session is discarded")
        #expect(setup.fake.calls.filter { $0 == "upload.chunk" }.count == 1, "not retried")
    }

    @Test func failedLastChunkLeavesNothing() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext("upload.chunk", FakeDriveState.error(403, "storageQuotaExceeded", "Full"))
        await #expect(throws: VFSError.self) { try await provider.writeAll(path("/f.bin"), data: Data("x".utf8)) }
        #expect(!setup.fake.exists("/f.bin"))
        #expect(setup.fake.openSessions == 0)
    }

    @Test func cancelledUploadLeavesNothing() async throws {
        let waiting = OSAllocatedUnfairLock(initialState: false)
        let provider = try await setup.provider(chunkSize: 4) { duration in
            waiting.withLock { $0 = true }
            try await Task.sleep(for: duration * 1000)
        }
        setup.fake.failNext("upload.chunk", StubResponse(status: 429, headers: ["Retry-After": "5"]))
        let target = try path("/f.bin")
        let task = Task {
            let writer = try await provider.write(target, options: WriteOptions())
            try await writer.write(Data("123456789".utf8))
            try await writer.commit()
        }
        while !waiting.withLock({ $0 }) {
            await Task.yield()
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!setup.fake.exists("/f.bin"))
        #expect(setup.fake.openSessions == 0)
    }

    @Test func damagedNewFileIsRemoved() async throws {
        let provider = try await setup.provider()
        setup.fake.tamperWithChecksums()
        await #expect(throws: VFSError.self) { try await provider.writeAll(path("/f.txt"), data: Data("x".utf8)) }
        #expect(!setup.fake.exists("/f.txt"))
    }

    @Test func nameTakenDuringTheUploadIsNotDuplicated() async throws {
        let provider = try await setup.provider()
        let writer = try await provider.write(path("/n.txt"), options: WriteOptions())
        try await writer.write(Data("mine".utf8))
        setup.fake.put("/n.txt", Data("theirs".utf8))
        await expectVFSError("alreadyExists") { try await writer.commit() }
        #expect(setup.fake.names(in: "/") == ["n.txt"])
        #expect(setup.fake.content("/n.txt") == Data("theirs".utf8))
    }

    @Test func writeIntoMissingFolderThrows() async throws {
        let provider = try await setup.provider()
        await expectVFSError("notFound") {
            _ = try await provider.write(path("/Missing/f.txt"), options: WriteOptions())
        }
    }

    @Test func namesWithQuotesAndPlusSignsSurviveTheQuery() async throws {
        let provider = try await setup.provider()
        let name = #"it's a+b \ c.txt"#
        try await provider.writeAll(path("/\(name)"), data: Data("q".utf8))
        #expect(setup.fake.content("/\(name)") == Data("q".utf8))
        let search = try #require(setup.fake.listQueries.last?["q"])
        #expect(search.hasSuffix(#"and name = 'it\'s a+b \\ c.txt'"#))
    }
}

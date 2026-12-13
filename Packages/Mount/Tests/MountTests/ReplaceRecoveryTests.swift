import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

/// A `MOVE` or `COPY` over an existing item parks it under a hidden name. An error or a dropped
/// request must not leave it there.
struct ReplaceRecoveryTests {
    /// `/src` with two files and `/dst` with one: a folder to replace.
    private func makeFolders() async throws -> InMemoryProvider {
        let memory = InMemoryProvider()
        for folder in ["/src", "/dst"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        for (path, text) in [("/src/1.txt", "one"), ("/src/2.txt", "two"), ("/dst/old.txt", "old")] {
            try await memory.writeAll(VFSPath(path), data: Data(text.utf8))
        }
        return memory
    }

    private func send(_ method: String, to provider: any FileSystemProvider) async -> RawResponse {
        await TestHTTP.send(method, "/Vol/src", headers: [("Destination", "/Vol/dst")], to: provider)
    }

    private func names(_ path: String, in provider: InMemoryProvider) async throws -> [String] {
        try await provider.listAll(VFSPath(path)).map(\.name).sorted()
    }

    private func expectUntouched(_ memory: InMemoryProvider) async throws {
        #expect(try await names("/", in: memory) == ["dst", "src"], "no backup left behind")
        #expect(try await names("/dst", in: memory) == ["old.txt"])
        #expect(try await names("/src", in: memory) == ["1.txt", "2.txt"])
    }

    @Test func aFolderCopyFailingHalfWayRestoresTheOldFolder() async throws {
        let memory = try await makeFolders()
        let provider = FaultyProvider(base: memory, faults: [Fault(.readChunk, after: 1)])
        #expect(await send("COPY", to: provider).status == 403)
        try await expectUntouched(memory)
    }

    @Test func aDroppedRequestRestoresTheOldFolder() async throws {
        let memory = try await makeFolders()
        let provider = try FaultyProvider(
            base: memory, faults: [Fault(.move, path: VFSPath("/src"), effect: .hang)], abortsWhenCancelled: true
        )
        let request = Task { await send("MOVE", to: provider).status }
        for _ in 0 ..< 2500 where await provider.callCount(.move) < 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        request.cancel()
        _ = await request.value
        try await expectUntouched(memory)
    }

    /// The half-made copy has to be removed although the request's task is cancelled.
    @Test func aDroppedFolderCopyRestoresTheOldFolder() async throws {
        let memory = try await makeFolders()
        let provider = FaultyProvider(
            base: memory, faults: [Fault(.readChunk, after: 1, effect: .hang)], abortsWhenCancelled: true
        )
        let request = Task { await send("COPY", to: provider).status }
        for _ in 0 ..< 2500 where await provider.callCount(.readChunk) < 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        request.cancel()
        _ = await request.value
        try await expectUntouched(memory)
    }

    @Test func aLostReplyToTheMoveCountsAsDone() async throws {
        let memory = try await makeFolders()
        let provider = try FaultyProvider(base: memory, faults: [Fault(.moveReply, path: VFSPath("/src"))])
        #expect(await send("MOVE", to: provider).status == 204)
        #expect(try await names("/", in: memory) == ["dst"])
        #expect(try await names("/dst", in: memory) == ["1.txt", "2.txt"])
    }

    @Test func aLostReplyToParkingRestoresTheOldFolder() async throws {
        let memory = try await makeFolders()
        let provider = try FaultyProvider(base: memory, faults: [Fault(.moveReply, path: VFSPath("/dst"), times: 1)])
        #expect(await send("MOVE", to: provider).status == 403)
        try await expectUntouched(memory)
    }
}

/// A dropped request ends the read stream early; what was read must not replace a file.
struct DroppedCopyTests {
    @Test func aDroppedCopyKeepsTheFileItWouldReplace() async throws {
        let memory = InMemoryProvider()
        try await memory.writeAll(VFSPath("/new.txt"), data: Data("new".utf8))
        try await memory.writeAll(VFSPath("/old.txt"), data: Data("old".utf8))
        let gate = FaultGate()
        let provider = FaultyProvider(base: memory, faults: [Fault(.readChunk, effect: .hold(gate))])
        let request = Task {
            await TestHTTP.send("COPY", "/Vol/new.txt", headers: [("Destination", "/Vol/old.txt")], to: provider).status
        }
        for _ in 0 ..< 2500 where await provider.callCount(.readChunk) < 1 {
            try await Task.sleep(for: .milliseconds(2))
        }
        request.cancel()
        _ = await request.value
        await gate.open()
        #expect(try await memory.readAll(VFSPath("/old.txt")) == Data("old".utf8))
    }
}

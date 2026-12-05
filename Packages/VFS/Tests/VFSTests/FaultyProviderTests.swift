import Core
import Foundation
import Testing
import VFS
import VFSContract
import VFSTestSupport

struct FaultyProviderTests {
    private func makeBase() async throws -> (InMemoryProvider, VFSPath) {
        let base = InMemoryProvider(chunkSize: 10)
        let file = try VFSPath("/f.bin")
        try await base.writeAll(file, data: Data(repeating: 7, count: 100))
        return (base, file)
    }

    /// Without faults the wrapper must behave exactly like the wrapped provider.
    @Test(arguments: ProviderContract.Case.allCases)
    func passesContractWithoutFaults(_ testCase: ProviderContract.Case) async throws {
        let base = InMemoryProvider(batchSize: 7, chunkSize: 1000)
        let scratch = try VFSPath("/scratch")
        try await base.makeDirectory(scratch)
        let outcome = try await ProviderContract.run(
            testCase,
            provider: FaultyProvider(base: base, faults: []),
            scratch: scratch
        )
        #expect(outcome == .passed)
    }

    @Test func readFailsAfterSomeChunks() async throws {
        let (base, file) = try await makeBase()
        let faulty = FaultyProvider(base: base, faults: [Fault(.readChunk, after: 3)])
        var received = 0
        await #expect(throws: VFSError.self) {
            for try await _ in faulty.read(file, range: nil) {
                received += 1
            }
        }
        #expect(received == 3)
    }

    @Test func failingWriteChunkCanBeRetried() async throws {
        let (base, _) = try await makeBase()
        let faulty = FaultyProvider(base: base, faults: [Fault(.writeChunk, after: 1, times: 1)])
        let writer = try await faulty.write(VFSPath("/out"), options: .init())
        try await writer.write(Data([1]))
        await #expect(throws: VFSError.self) { try await writer.write(Data([2])) }
        try await writer.write(Data([3]))
        try await writer.commit()
        #expect(try await base.readAll(VFSPath("/out")) == Data([1, 3]))
        #expect(await faulty.callCount(.writeChunk) == 3)
    }

    @Test func faultsMatchOnlyTheirPath() async throws {
        let (base, file) = try await makeBase()
        let other = try VFSPath("/other")
        let faulty = FaultyProvider(base: base, faults: [Fault(.stat, path: other)])
        _ = try await faulty.stat(file)
        await #expect(throws: VFSError.self) { _ = try await faulty.stat(other) }
    }

    @Test func hangEndsWithCancellation() async throws {
        let (base, file) = try await makeBase()
        let faulty = FaultyProvider(base: base, faults: [Fault(.delete, effect: .hang)])
        let task = Task { try await faulty.delete(file, recursive: false) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await base.stat(file).kind == .file, "a cancelled call must not reach the base")
    }

    @Test func forwardsOptionalProtocols() async throws {
        let (base, file) = try await makeBase()
        let faulty = FaultyProvider(base: base, faults: [])
        try await faulty.copy(file, to: VFSPath("/copy"), options: .init(), progress: { _ in })
        let location = try await faulty.trash(file)
        #expect(try location == VFSPath("/.Trash/f.bin"))
    }
}

struct InMemoryOptionalTests {
    @Test func trashKeepsSameNamedItemsApart() async throws {
        let provider = InMemoryProvider()
        let file = try VFSPath("/a.txt")
        try await provider.writeAll(file, data: Data("1".utf8))
        let first = try await provider.trash(file)
        try await provider.writeAll(file, data: Data("2".utf8))
        let second = try await provider.trash(file)
        #expect(try first == VFSPath("/.Trash/a.txt"))
        #expect(try second == VFSPath("/.Trash/a.txt 2"))
        // Put Back is a plain move from the reported location.
        try await provider.move(#require(first), to: file)
        #expect(try await provider.readAll(file) == Data("1".utf8))
    }
}

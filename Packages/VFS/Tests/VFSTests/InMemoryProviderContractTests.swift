import Core
import Foundation
import Testing
import VFS
import VFSContract
import VFSTestSupport

/// Runs the shared contract against the in-memory reference provider. Every real provider repeats
/// this file with its own factory and a temp scratch directory.
struct InMemoryProviderContractTests {
    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        // A small batch size forces `list` to yield many batches.
        let provider = InMemoryProvider(batchSize: 7, chunkSize: 1000)
        let scratch = try VFSPath("/scratch")
        try await provider.makeDirectory(scratch)
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: scratch)
        #expect(outcome == .passed, "the reference provider supports every capability")
    }
}

struct InMemoryProviderTests {
    @Test func listYieldsInBatches() async throws {
        let provider = InMemoryProvider(batchSize: 10)
        for index in 0 ..< 25 {
            try await provider.writeAll(VFSPath.root.appending("f\(index)"), data: Data())
        }
        var sizes: [Int] = []
        for try await batch in provider.list(.root) {
            sizes.append(batch.count)
        }
        #expect(sizes == [10, 10, 5])
    }

    @Test func stoppingListIterationEarlyIsSafe() async throws {
        let provider = InMemoryProvider(batchSize: 1)
        for index in 0 ..< 50 {
            try await provider.writeAll(VFSPath.root.appending("f\(index)"), data: Data())
        }
        for try await _ in provider.list(.root) {
            break // the producer task gets cancelled through onTermination
        }
        #expect(try await provider.listAll(.root).count == 50)
    }

    @Test func commitFailsIfDestinationAppearedMeanwhile() async throws {
        let provider = InMemoryProvider()
        let path = try VFSPath("/race.txt")
        let writer = try await provider.write(path, options: .init())
        try await writer.write(Data("mine".utf8))
        try await provider.writeAll(path, data: Data("theirs".utf8))
        await #expect(throws: VFSError.self) { try await writer.commit() }
        #expect(try await provider.readAll(path) == Data("theirs".utf8))
    }

    @Test func watchIsUnsupported() {
        let provider = InMemoryProvider()
        #expect(provider.watch(.root) == nil)
        #expect(!provider.capabilities.contains(.watch))
    }
}

struct ProviderContractTests {
    @Test func skipsCasesWhenCapabilitiesAreMissing() async throws {
        let outcome = try await ProviderContract.run(
            .readByteRange,
            provider: ReadOnlyStub(),
            scratch: .root
        )
        #expect(outcome == .skipped(missing: [.makeDirectory, .write, .randomAccess]))
    }
}

/// A provider without any capabilities, used to check how the contract skips cases.
private struct ReadOnlyStub: FileSystemProvider {
    let id = ProviderID("stub")
    let capabilities: ProviderCapabilities = []
    func list(_: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func stat(_ path: VFSPath) async throws -> FileItem {
        FileItem(path: path, kind: .directory)
    }

    func read(_: VFSPath, range _: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func write(
        _: VFSPath,
        options _: WriteOptions
    ) async throws -> any FileWriter {
        throw VFSError.unsupported("write")
    }

    func move(_: VFSPath, to _: VFSPath) async throws {
        throw VFSError.unsupported("move")
    }

    func delete(_: VFSPath, recursive _: Bool) async throws {
        throw VFSError.unsupported("delete")
    }

    func makeDirectory(_: VFSPath) async throws {
        throw VFSError.unsupported("makeDirectory")
    }

    func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

struct VFSErrorTests {
    @Test func newErrorsHaveDescriptions() throws {
        let path = try VFSPath("/Users/x/secret")
        #expect(VFSError.permissionDenied(path).errorDescription?.contains("secret") == true)
        #expect(VFSError.crossDevice(from: path, to: .root).errorDescription?.contains("secret") == true)
    }
}

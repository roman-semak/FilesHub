import Core
import Foundation
import Providers
import Testing
import VFS

/// Destructive-path tests (CLAUDE.md): cancellation midway, errors midway, races.
struct LocalFileWriterTests {
    let provider = LocalProvider()

    @Test func tempFileIsHiddenDpartAndGoneAfterCommit() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.path.appending("report.pdf")
        let writer = try await provider.write(file, options: .init())
        try await writer.write(Data(count: 10))

        let during = try await provider.listAll(temp.path).map(\.name)
        #expect(during.count == 1)
        #expect(during.allSatisfy { $0.hasPrefix(".report.pdf.") && $0.hasSuffix(".dpart") })

        try await writer.commit()
        #expect(try await provider.listAll(temp.path).map(\.name) == ["report.pdf"])
    }

    @Test func cancellationMidwayLeavesNothing() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.path.appending("big.bin")
        let firstChunkWritten = AsyncStream<Void>.makeStream()

        // Simulates the operation engine: it writes chunks until cancelled, then aborts.
        let copy = Task {
            let writer = try await provider.write(file, options: .init())
            do {
                while true {
                    try Task.checkCancellation()
                    try await writer.write(Data(count: 64 * 1024))
                    firstChunkWritten.continuation.yield()
                    try await Task.sleep(for: .milliseconds(5))
                }
            } catch {
                await writer.abort()
                throw error
            }
        }
        for await _ in firstChunkWritten.stream {
            break
        }
        copy.cancel()
        _ = await copy.result

        #expect(try await provider.listAll(temp.path).isEmpty, "no destination and no .dpart may remain")
    }

    @Test func parentRemovedMidwayFailsCommitWithoutDestination() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let dir = try temp.path.appending("dir")
        try await provider.makeDirectory(dir)
        let file = try dir.appending("f.bin")
        let writer = try await provider.write(file, options: .init())
        try await writer.write(Data(count: 1024))

        try FileManager.default.removeItem(atPath: dir.string)
        await #expect(throws: VFSError.self) { try await writer.commit() }
        await writer.abort() // still safe after a failed commit
        #expect(!FileManager.default.fileExists(atPath: file.string))
    }

    @Test func commitNeverReplacesFileThatAppearedMeanwhile() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.path.appending("race.txt")
        let writer = try await provider.write(file, options: .init())
        try await writer.write(Data("mine".utf8))
        try Data("theirs".utf8).write(to: URL(fileURLWithPath: file.string))

        await #expect {
            try await writer.commit()
        } throws: { error in
            if case VFSError.alreadyExists = error {
                return true
            }
            return false
        }
        #expect(try await provider.readAll(file) == Data("theirs".utf8))
        #expect(try await provider.listAll(temp.path).map(\.name) == ["race.txt"], "temp must be cleaned up")
    }

    @Test func droppedWriterCleansUpItsTempFile() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        do {
            let writer = try await provider.write(temp.path.appending("forgotten"), options: .init())
            try await writer.write(Data(count: 10))
        }
        // The actor's deinit runs when the last reference is released. Poll briefly to avoid flakiness.
        var remaining = try await provider.listAll(temp.path)
        for _ in 0 ..< 50 where !remaining.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            remaining = try await provider.listAll(temp.path)
        }
        #expect(remaining.isEmpty)
    }

    @Test func writingOverDirectoryIsRejected() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let dir = try temp.path.appending("dir")
        try await provider.makeDirectory(dir)
        await #expect {
            _ = try await provider.write(dir, options: .init(overwrite: true))
        } throws: { error in
            if case VFSError.isADirectory = error {
                return true
            }
            return false
        }
    }

    @Test func veryLongNamesStillGetATempFile() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let name = String(repeating: "я", count: 120) + ".txt" // 244 bytes, near NAME_MAX
        try await provider.writeAll(temp.path.appending(name), data: Data("x".utf8))
        #expect(try await provider.listAll(temp.path).map(\.name) == [name])
    }
}

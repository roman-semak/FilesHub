import Core
import Foundation
import Testing
import VFS
@testable import Providers

extension FTPServerSuite {
    /// Overwriting on a server that won't rename onto a file: the old one is parked first. The
    /// test server behaves so in folders named `no-replace-…`.
    struct FTPReplaceTests {
        private let server: FTPTestServer
        private let temp: TempDirectory

        init() throws {
            server = try #require(FTPTestServer.current)
            temp = try TempDirectory()
        }

        /// A fresh folder with `f.txt` ("old"), and a writer that replaces it, holding "new".
        private func withReplacingWriter(
            _ body: (FTPProvider, FTPFileWriter, VFSPath) async throws -> Void
        ) async throws {
            defer { temp.remove() }
            let profile = server.profile(.ftp)
            let provider = try await FTPProvider(
                profile: profile, context: server.context(folder: temp.url, profile: profile)
            )
            let sandbox = try VFSPath("/no-replace-\(UUID().uuidString.prefix(8))")
            try await provider.makeDirectory(sandbox)
            do {
                let file = try sandbox.appending("f.txt")
                try await provider.writeAll(file, data: Data("old".utf8))
                let writer = try await provider.write(file, options: WriteOptions(overwrite: true))
                try await writer.write(Data("new".utf8))
                try await body(provider, #require(writer as? FTPFileWriter), sandbox)
            } catch {
                try? await provider.delete(sandbox, recursive: true)
                throw error
            }
            try await provider.delete(sandbox, recursive: true)
        }

        private func content(of sandbox: VFSPath, in provider: FTPProvider) async throws -> [String: String] {
            var result: [String: String] = [:]
            for item in try await provider.listAll(sandbox) {
                result[item.name] = try await String(bytes: provider.readAll(item.path), encoding: .utf8)
            }
            return result
        }

        @Test func replacingLeavesOnlyTheNewFile() async throws {
            try await withReplacingWriter { provider, writer, sandbox in
                let parked = ParkedFlag()
                await writer.onParked { await parked.set() }
                try await writer.commit()
                #expect(await parked.isSet, "the server refused the plain rename")
                let files = try await content(of: sandbox, in: provider)
                #expect(files == ["f.txt": "new"])
            }
        }

        @Test func cancelWhileTheNewFileIsRenamedInRestoresTheOldOne() async throws {
            try await withReplacingWriter { provider, writer, sandbox in
                // The hook runs inside `commit`, so this cancels the committing task.
                await writer.onParked { withUnsafeCurrentTask { $0?.cancel() } }
                let commit = Task { try await writer.commit() }
                await #expect(throws: (any Error).self) { try await commit.value }
                let files = try await content(of: sandbox, in: provider)
                #expect(files == ["f.txt": "old"])
            }
        }
    }
}

private actor ParkedFlag {
    private(set) var isSet = false

    func set() {
        isSet = true
    }
}

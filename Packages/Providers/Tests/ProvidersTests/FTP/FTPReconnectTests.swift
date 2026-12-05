import Core
import Foundation
import Testing
import VFS
@testable import Providers

extension FTPServerSuite {
    /// The control connection drops in the middle of a transfer (M3 step 7): the transfer fails,
    /// nothing half-written stays behind, and trying again reconnects and succeeds.
    ///
    /// Only the control connection goes through the relay: data connections go straight to the
    /// passive port the server announces.
    struct FTPReconnectTests {
        private let server: FTPTestServer
        private let temp: TempDirectory

        init() throws {
            server = try #require(FTPTestServer.current)
            temp = try TempDirectory()
        }

        private func withRelayedProvider(
            _ body: (FTPProvider, TCPRelay, VFSPath) async throws -> Void
        ) async throws {
            defer { temp.remove() }
            let relay = try await TCPRelay(host: server.host, port: server.port)
            let profile = server.profile(.ftp, port: Int(relay.port))
            let provider = try await FTPProvider(
                profile: profile,
                context: server.context(folder: temp.url, profile: profile)
            )
            let sandbox = try VFSPath("/drop-\(UUID().uuidString.prefix(8))")
            try await provider.makeDirectory(sandbox)
            do {
                try await body(provider, relay, sandbox)
            } catch {
                try? await provider.delete(sandbox, recursive: true)
                throw error
            }
            try await provider.delete(sandbox, recursive: true)
        }

        @Test func droppedDownloadFailsAndRetrySucceeds() async throws {
            try await withRelayedProvider { provider, relay, sandbox in
                let file = try sandbox.appending("big.bin")
                let content = Data((0 ..< 8_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
                let writer = try await provider.write(file, options: WriteOptions())
                try await writer.write(content)
                try await writer.commit()

                var received = 0
                let error = await #expect(throws: VFSError.self) {
                    for try await chunk in provider.read(file, range: nil) {
                        if received == 0 {
                            relay.cutAll()
                        }
                        received += chunk.count
                    }
                }
                #expect(error.map(isConnectionLost) == true, "\(String(describing: error)) after \(received)")

                #expect(try await provider.readAll(file) == content)
            }
        }

        @Test func droppedUploadLeavesNoTempFileAndRetrySucceeds() async throws {
            try await withRelayedProvider { provider, relay, sandbox in
                let file = try sandbox.appending("up.bin")
                let writer = try await provider.write(file, options: WriteOptions())
                try await writer.write(Data(repeating: 7, count: 64 * 1024))
                relay.cutAll()
                let error = await #expect(throws: VFSError.self) {
                    for _ in 0 ..< 50 {
                        try await writer.write(Data(repeating: 7, count: 64 * 1024))
                    }
                    try await writer.commit()
                }
                #expect(error.map(isConnectionLost) == true)
                await writer.abort()
                #expect(try await provider.listAll(sandbox).isEmpty)

                let retry = try await provider.write(file, options: WriteOptions())
                try await retry.write(Data("done".utf8))
                try await retry.commit()
                #expect(try await provider.readAll(file) == Data("done".utf8))
                #expect(try await provider.listAll(sandbox).map(\.name) == ["up.bin"])
            }
        }

        @Test func listingAfterADropReconnects() async throws {
            try await withRelayedProvider { provider, relay, sandbox in
                let before = try await provider.listAll(sandbox)
                relay.cutAll()
                let after = try await provider.listAll(sandbox)
                #expect(before.isEmpty && after.isEmpty)
            }
        }
    }
}

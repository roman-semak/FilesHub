import Core
import Foundation
import Testing
import VFS
@testable import Providers

/// The connection drops in the middle of a transfer (M3 step 7): the transfer fails with
/// "connection lost", nothing half-written stays behind, and trying again reconnects and succeeds.
@Suite(.enabled(if: SFTPTestServer.current != nil, "needs Tests/Integration/servers.sh and DUALPANE_INTEGRATION=1"))
struct SFTPReconnectTests {
    private let server: SFTPTestServer
    private let temp: TempDirectory

    init() throws {
        server = try #require(SFTPTestServer.current)
        temp = try TempDirectory()
    }

    /// A provider that talks to the server through `relay`, and a fresh folder for the test.
    private func withRelayedProvider(
        _ body: (SFTPProvider, TCPRelay, VFSPath) async throws -> Void
    ) async throws {
        defer { temp.remove() }
        let relay = try await TCPRelay(host: server.host, port: server.port)
        let provider = try await SFTPProvider(
            profile: server.profile(port: Int(relay.port)),
            context: server.context(folder: temp.url, trusted: true, trustedPort: Int(relay.port)),
            chunkSize: 4096
        )
        let sandbox = try server.root.appending("drop-\(UUID().uuidString.prefix(8))")
        try await provider.makeDirectory(sandbox)
        defer { try? FileManager.default.removeItem(atPath: sandbox.string) }
        try await body(provider, relay, sandbox)
        await provider.disconnect()
    }

    @Test func droppedDownloadFailsAsConnectionLostAndRetrySucceeds() async throws {
        try await withRelayedProvider { provider, relay, sandbox in
            let file = try sandbox.appending("big.bin")
            let content = Data((0 ..< 1_000_000).map { UInt8(truncatingIfNeeded: $0) })
            // The server's root is a local folder, so the fixture is written straight to disk.
            try content.write(to: URL(filePath: file.string))

            var received = 0
            let error = await #expect(throws: VFSError.self) {
                for try await chunk in provider.read(file, range: nil) {
                    if received == 0 {
                        relay.cutAll()
                    }
                    received += chunk.count
                }
            }
            #expect(received < content.count)
            #expect(error.map(isConnectionLost) == true)

            #expect(try await provider.readAll(file) == content)
        }
    }

    /// SFTP can't rename onto a file, so the old one is parked first.
    @Test func connectionLostMidReplaceRestoresTheOldFile() async throws {
        try await withRelayedProvider { provider, relay, sandbox in
            let file = try sandbox.appending("f.txt")
            try Data("old".utf8).write(to: URL(filePath: file.string))
            let writer = try await provider.write(file, options: WriteOptions(overwrite: true))
            try await writer.write(Data("new".utf8))
            let sftpWriter = try #require(writer as? SFTPFileWriter)
            await sftpWriter.onParked { relay.cutAll() }
            await #expect(throws: VFSError.self) { try await writer.commit() }
            // The server's root is a local folder: look straight at the disk.
            #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.string) == ["f.txt"])
            #expect(try Data(contentsOf: URL(filePath: file.string)) == Data("old".utf8))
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
            #expect(error.map(isConnectionLost) == true, "\(String(describing: error))")
            // What the operation engine does with a failed item before asking "Try Again?".
            await writer.abort()
            #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.string).isEmpty)

            let retry = try await provider.write(file, options: WriteOptions())
            try await retry.write(Data("done".utf8))
            try await retry.commit()
            #expect(try await provider.readAll(file) == Data("done".utf8))
            #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.string) == ["up.bin"])
        }
    }

    @Test func listingAfterADropReconnects() async throws {
        try await withRelayedProvider { provider, relay, sandbox in
            #expect(try await provider.listAll(sandbox).isEmpty)
            relay.cutAll()
            // The provider notices the dead session and opens a new one; no error for the user.
            try await waitUntilSessionNoticesDrop()
            #expect(try await provider.listAll(sandbox).isEmpty)
        }
    }

    /// The SSH client learns about a reset asynchronously; give it a moment.
    private func waitUntilSessionNoticesDrop() async throws {
        try await Task.sleep(for: .milliseconds(200))
    }
}

/// Whether a provider error says the connection went away (what the retry dialog shows).
func isConnectionLost(_ error: VFSError) -> Bool {
    if case let .underlying(_, underlying) = error, let remote = underlying as? RemoteError {
        return remote == .connectionLost
    }
    return false
}

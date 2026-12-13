import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
import VFSContract
@testable import Providers

/// Settings of the local test sshd started by `Tests/Integration/servers.sh`.
struct SFTPTestServer {
    let host: String
    let port: Int
    let user: String
    let keyPath: String
    let hostKeyPath: String
    let root: VFSPath

    /// `nil` unless `DUALPANE_INTEGRATION=1` and the server env was loaded.
    static let current: SFTPTestServer? = {
        let env = ProcessInfo.processInfo.environment
        guard env["DUALPANE_INTEGRATION"] == "1",
              let host = env["DUALPANE_IT_SFTP_HOST"], let port = env["DUALPANE_IT_SFTP_PORT"].flatMap(Int.init),
              let user = env["DUALPANE_IT_SFTP_USER"], let key = env["DUALPANE_IT_SFTP_KEY"],
              let hostKey = env["DUALPANE_IT_SFTP_HOST_KEY"],
              let root = env["DUALPANE_IT_SFTP_ROOT"].flatMap({ try? VFSPath($0) })
        else { return nil }
        return SFTPTestServer(host: host, port: port, user: user, keyPath: key, hostKeyPath: hostKey, root: root)
    }()

    var profile: ConnectionProfile {
        profile(port: port)
    }

    /// The profile pointed at another port (a ``TCPRelay`` in front of the server).
    func profile(port: Int) -> ConnectionProfile {
        ConnectionProfile(
            name: "test",
            kind: .sftp,
            host: host,
            port: port,
            user: user,
            auth: .privateKey(path: keyPath)
        )
    }

    var hostKey: HostKey? {
        (try? String(contentsOfFile: hostKeyPath, encoding: .utf8)).flatMap { HostKey(openSSH: $0) }
    }

    /// A context whose trusted-key file lives in `folder`; optionally pre-seeded with the server's key.
    func context(
        folder: URL,
        trusted: Bool,
        trustedPort: Int? = nil,
        prompter: ScriptedPrompter = ScriptedPrompter()
    ) async throws -> SFTPConnectionContext {
        let store = TrustedHostKeyStore(fileURL: folder.appending(path: "known_hosts"), systemFiles: [])
        if trusted, let hostKey {
            try await store.trust(hostKey, host: host, port: trustedPort ?? port)
        }
        return SFTPConnectionContext(
            secrets: InMemorySecretStore(), prompter: prompter, hostKeys: store, sshConfig: SSHConfig(text: ""),
            environment: .current, connectTimeout: .seconds(5)
        )
    }
}

@Suite(.enabled(if: SFTPTestServer.current != nil, "needs Tests/Integration/servers.sh and DUALPANE_INTEGRATION=1"))
struct SFTPIntegrationTests {
    private let server: SFTPTestServer
    private let temp: TempDirectory

    init() throws {
        server = try #require(SFTPTestServer.current)
        temp = try TempDirectory()
    }

    /// A fresh folder under the server root for one test, removed afterwards.
    private func withSandbox(_ body: (SFTPProvider, VFSPath) async throws -> Void) async throws {
        defer { temp.remove() }
        let provider = try await SFTPProvider(
            profile: server.profile, context: server.context(folder: temp.url, trusted: true), batchSize: 16,
            chunkSize: 4096
        )
        let sandbox = try server.root.appending("run-\(UUID().uuidString.prefix(8))")
        try await provider.makeDirectory(sandbox)
        do {
            try await body(provider, sandbox)
        } catch {
            try? await provider.delete(sandbox, recursive: true)
            await provider.disconnect()
            throw error
        }
        try await provider.delete(sandbox, recursive: true)
        await provider.disconnect()
    }

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        try await withSandbox { provider, sandbox in
            let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: sandbox)
            if case let .skipped(missing) = outcome {
                #expect(!missing.isSubset(of: provider.capabilities))
            }
        }
    }

    @Test func connectReturnsTheHomeFolder() async throws {
        try await withSandbox { provider, _ in
            let home = try await provider.connect()
            #expect(!home.isRoot)
        }
    }

    @Test func overwriteLeavesNoTempFilesBehind() async throws {
        try await withSandbox { provider, sandbox in
            let file = try sandbox.appending("f.txt")
            for content in ["one", "two"] {
                let writer = try await provider.write(file, options: WriteOptions(overwrite: true))
                try await writer.write(Data(content.utf8))
                try await writer.commit()
            }
            let names = try await provider.listAll(sandbox).map(\.name)
            #expect(names == ["f.txt"])
            #expect(try await provider.readAll(file) == Data("two".utf8))
        }
    }

    @Test func abortedUploadLeavesNothing() async throws {
        try await withSandbox { provider, sandbox in
            let writer = try await provider.write(sandbox.appending("big.bin"), options: WriteOptions())
            try await writer.write(Data(repeating: 1, count: 300_000))
            await writer.abort()
            #expect(try await provider.listAll(sandbox).isEmpty)
        }
    }

    /// Cancel (and quitting) abort the writer from the cancelled task itself.
    @Test func abortFromACancelledTaskLeavesNothing() async throws {
        try await withSandbox { provider, sandbox in
            let writer = try await provider.write(sandbox.appending("c.bin"), options: WriteOptions())
            try await writer.write(Data(repeating: 7, count: 2_000_000))
            // The temp file has to be there, or there is nothing to prove.
            for _ in 0 ..< 500 where try await provider.listAll(sandbox).isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(try await provider.listAll(sandbox).count == 1)
            let task = Task {
                try? await Task.sleep(for: .seconds(60))
                await writer.abort()
            }
            task.cancel()
            await task.value
            #expect(try await provider.listAll(sandbox).isEmpty)
        }
    }

    @Test func droppedWriterCleansUpItsTempFile() async throws {
        try await withSandbox { provider, sandbox in
            do {
                let writer = try await provider.write(sandbox.appending("dropped.bin"), options: WriteOptions())
                try await writer.write(Data(repeating: 2, count: 10000))
            }
            // The cleanup runs in a background Task after deinit; give it a moment.
            for _ in 0 ..< 50 where try await !provider.listAll(sandbox).isEmpty {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(try await provider.listAll(sandbox).isEmpty)
        }
    }

    @Test func unknownHostKeyIsAskedAndRejectionStops() async throws {
        defer { temp.remove() }
        let prompter = ScriptedPrompter(trust: [.reject])
        let provider = try await SFTPProvider(profile: server.profile, context: server.context(
            folder: temp.url, trusted: false, prompter: prompter
        ))
        await #expect(throws: RemoteError.serverNotTrusted) { _ = try await provider.connect() }
        let asked = await prompter.asked
        guard case let .trust(request)? = asked.first else {
            Issue.record("expected a trust question, got \(asked)")
            return
        }
        #expect(request.reason == .unknown)
        #expect(request.fingerprint == server.hostKey?.fingerprint)
    }

    @Test func acceptedAndSavedHostKeyIsNotAskedAgain() async throws {
        defer { temp.remove() }
        let first = ScriptedPrompter(trust: [.acceptAndSave])
        let provider = try await SFTPProvider(profile: server.profile, context: server.context(
            folder: temp.url, trusted: false, prompter: first
        ))
        _ = try await provider.connect()
        await provider.disconnect()

        let second = ScriptedPrompter()
        let again = try await SFTPProvider(profile: server.profile, context: server.context(
            folder: temp.url, trusted: false, prompter: second
        ))
        _ = try await again.connect()
        await again.disconnect()
        #expect(await second.asked.isEmpty)
    }

    @Test func changedHostKeyIsReportedAsSuch() async throws {
        defer { temp.remove() }
        let store = TrustedHostKeyStore(fileURL: temp.url.appending(path: "known_hosts"), systemFiles: [])
        let impostor = HostKey(algorithm: "ssh-ed25519", data: Data(repeating: 9, count: 51))
        try await store.trust(impostor, host: server.host, port: server.port)
        let prompter = ScriptedPrompter(trust: [.reject])
        var context = try await server.context(folder: temp.url, trusted: false, prompter: prompter)
        context.hostKeys = store
        let provider = SFTPProvider(profile: server.profile, context: context)
        await #expect(throws: RemoteError.hostKeyChanged) { _ = try await provider.connect() }
        guard case let .trust(request)? = await prompter.asked.first else {
            Issue.record("expected a trust question")
            return
        }
        #expect(request.reason == .changed(previousFingerprint: impostor.fingerprint))
    }

    @Test func unauthorizedKeyFailsLogin() async throws {
        defer { temp.remove() }
        let stranger = try KeyGen.make("ed25519", in: temp.url)
        var profile = server.profile
        profile.auth = .privateKey(path: stranger)
        let provider = try await SFTPProvider(
            profile: profile,
            context: server.context(folder: temp.url, trusted: true)
        )
        // The test sshd allows only public keys, so there is no password fallback to ask for.
        await #expect(throws: RemoteError.authenticationFailed) { _ = try await provider.connect() }
    }

    @Test func unreachableServer() async throws {
        defer { temp.remove() }
        var profile = server.profile
        profile.port = 1 // nothing listens there
        let provider = try await SFTPProvider(
            profile: profile,
            context: server.context(folder: temp.url, trusted: true)
        )
        await #expect {
            _ = try await provider.connect()
        } throws: { error in
            if case .unreachable = error as? RemoteError {
                return true
            }
            return false
        }
    }
}

import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
import VFSContract
@testable import Providers

/// Settings of the local pyftpdlib server started by `Tests/Integration/servers.sh`.
struct FTPTestServer {
    let host: String
    let port: Int
    let user: String
    let password: String
    let certificatePath: String

    static let current: FTPTestServer? = {
        let env = ProcessInfo.processInfo.environment
        guard env["DUALPANE_INTEGRATION"] == "1",
              let host = env["DUALPANE_IT_FTP_HOST"], let port = env["DUALPANE_IT_FTP_PORT"].flatMap(Int.init),
              let user = env["DUALPANE_IT_FTP_USER"], let passwordFile = env["DUALPANE_IT_FTP_PASSWORD_FILE"],
              let password = try? String(contentsOfFile: passwordFile, encoding: .utf8),
              let cert = env["DUALPANE_IT_FTP_CERT"]
        else { return nil }
        return FTPTestServer(host: host, port: port, user: user, password: password, certificatePath: cert)
    }()

    /// A profile for this server, or for a ``TCPRelay`` in front of it when `port` is given.
    func profile(_ kind: ConnectionKind, port: Int? = nil) -> ConnectionProfile {
        ConnectionProfile(name: "test", kind: kind, host: host, port: port ?? self.port, user: user)
    }

    /// The server's certificate as the provider will see it.
    var certificate: X509Certificate? {
        (try? String(contentsOfFile: certificatePath, encoding: .utf8))
            .flatMap { CurlEasy.derFromPEM($0) }
            .flatMap(X509Certificate.init(der:))
    }

    /// A context with the password saved and (for TLS) the certificate trusted, unless told otherwise.
    func context(
        folder: URL, prompter: ScriptedPrompter = ScriptedPrompter(), savedPassword: String? = nil,
        trusted: Bool = true,
        profile: ConnectionProfile
    ) async throws -> FTPConnectionContext {
        let secrets = InMemorySecretStore()
        if let password = savedPassword ?? (savedPassword == nil ? password : nil) {
            try await secrets.setSecret(password, for: SecretKey(profileID: profile.id, kind: .password))
        }
        let certificates = TrustedCertificateStore(fileURL: folder.appending(path: "certs.json"))
        if trusted, let certificate {
            try await certificates.trust(
                .init(certificateFingerprint: certificate.fingerprint, publicKeyPin: certificate.publicKeyPin),
                host: host, port: port
            )
        }
        return FTPConnectionContext(secrets: secrets, prompter: prompter, certificates: certificates, connectTimeout: 5)
    }
}

extension FTPServerSuite {
    struct FTPIntegrationTests {
        private let server: FTPTestServer
        private let temp: TempDirectory

        init() throws {
            server = try #require(FTPTestServer.current)
            temp = try TempDirectory()
        }

        private func withSandbox(
            _ kind: ConnectionKind,
            _ body: (FTPProvider, VFSPath) async throws -> Void
        ) async throws {
            defer { temp.remove() }
            let profile = server.profile(kind)
            let provider = try await FTPProvider(
                profile: profile, context: server.context(folder: temp.url, profile: profile), batchSize: 16
            )
            let sandbox = try VFSPath("/run-\(UUID().uuidString.prefix(8))")
            try await provider.makeDirectory(sandbox)
            do {
                try await body(provider, sandbox)
            } catch {
                try? await provider.delete(sandbox, recursive: true)
                throw error
            }
            try await provider.delete(sandbox, recursive: true)
        }

        @Test(arguments: ProviderContract.Case.allCases)
        func contractPlain(_ testCase: ProviderContract.Case) async throws {
            try await withSandbox(.ftp) { provider, sandbox in
                try await Self.expectPassedOrSkippedForMissingCapability(testCase, provider, sandbox)
            }
        }

        static func expectPassedOrSkippedForMissingCapability(
            _ testCase: ProviderContract.Case, _ provider: FTPProvider, _ sandbox: VFSPath
        ) async throws {
            let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: sandbox)
            if case let .skipped(missing) = outcome {
                #expect(!missing.isSubset(of: provider.capabilities))
                #expect(!missing.isDisjoint(with: [.trash, .nativeCopy]), "only trash/native copy may be skipped")
            }
        }

        @Test(arguments: ProviderContract.Case.allCases)
        func contractExplicitTLS(_ testCase: ProviderContract.Case) async throws {
            try await withSandbox(.ftps) { provider, sandbox in
                try await Self.expectPassedOrSkippedForMissingCapability(testCase, provider, sandbox)
            }
        }

        @Test func largeFileRoundTripAndRanges() async throws {
            try await withSandbox(.ftps) { provider, sandbox in
                let file = try sandbox.appending("big.bin")
                let payload = Data((0 ..< 3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
                let writer = try await provider.write(file, options: WriteOptions())
                for start in stride(from: 0, to: payload.count, by: 100_000) {
                    try await writer.write(payload[start ..< min(start + 100_000, payload.count)])
                }
                try await writer.commit()
                #expect(try await provider.stat(file).size == Int64(payload.count))
                #expect(try await provider.readAll(file) == payload)
                #expect(try await provider
                    .readAll(file, range: 1_000_000 ..< 1_000_010) == payload[1_000_000 ..< 1_000_010])
                #expect(try await provider.listAll(sandbox).map(\.name) == ["big.bin"])
            }
        }

        @Test func modificationTimeIsKept() async throws {
            try await withSandbox(.ftp) { provider, sandbox in
                let file = try sandbox.appending("dated.txt")
                let date = Date(timeIntervalSince1970: 1_700_000_000)
                let writer = try await provider.write(file, options: WriteOptions(modified: date))
                try await writer.write(Data("x".utf8))
                try await writer.commit()
                #expect(try await provider.stat(file).modified == date)
            }
        }

        @Test func cancelledReadStopsAndUploadAbortLeavesNothing() async throws {
            try await withSandbox(.ftp) { provider, sandbox in
                let file = try sandbox.appending("f.bin")
                let writer = try await provider.write(file, options: WriteOptions())
                try await writer.write(Data(repeating: 7, count: 2_000_000))
                await writer.abort()
                #expect(try await provider.listAll(sandbox).isEmpty)

                let complete = try await provider.write(file, options: WriteOptions())
                try await complete.write(Data(repeating: 7, count: 5_000_000))
                try await complete.commit()
                var received = 0
                for try await chunk in provider.read(file, range: nil) {
                    received += chunk.count
                    if received > 100_000 {
                        break
                    }
                }
                #expect(received > 0 && received < 5_000_000)
                // The connection is usable afterwards.
                #expect(try await provider.listAll(sandbox).map(\.name) == ["f.bin"])
            }
        }

        /// Cancel (and quitting) abort the writer from the cancelled task itself.
        @Test func abortFromACancelledTaskLeavesNothing() async throws {
            try await withSandbox(.ftp) { provider, sandbox in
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

        @Test func untrustedCertificateIsAskedOnceAndPinned() async throws {
            defer { temp.remove() }
            let profile = server.profile(.ftps)
            let prompter = ScriptedPrompter(trust: [.acceptAndSave])
            let context = try await server.context(
                folder: temp.url,
                prompter: prompter,
                trusted: false,
                profile: profile
            )
            let provider = FTPProvider(profile: profile, context: context)
            _ = try await provider.connect()
            guard case let .trust(request)? = await prompter.asked.first else {
                Issue.record("expected a trust question")
                return
            }
            #expect(request.fingerprint == server.certificate?.fingerprint)
            guard case .untrusted = request.reason else {
                Issue.record("expected .untrusted, got \(request.reason)")
                return
            }
            let saved = await context.certificates.entry(host: server.host, port: server.port)
            #expect(saved?.publicKeyPin == server.certificate?.publicKeyPin)

            let silent = ScriptedPrompter()
            var again = context
            again.prompter = silent
            _ = try await FTPProvider(profile: profile, context: again).connect()
            #expect(await silent.asked.isEmpty)
        }

        @Test func rejectedCertificateAndChangedPin() async throws {
            defer { temp.remove() }
            let profile = server.profile(.ftps)
            let rejecting = try await server.context(
                folder: temp.url, prompter: ScriptedPrompter(trust: [.reject]), trusted: false, profile: profile
            )
            await #expect(throws: RemoteError.serverNotTrusted) {
                _ = try await FTPProvider(profile: profile, context: rejecting).connect()
            }

            let changed = try await server.context(
                folder: temp.url, prompter: ScriptedPrompter(trust: [.reject]), trusted: false, profile: profile
            )
            try await changed.certificates.trust(
                .init(
                    certificateFingerprint: "OLD",
                    publicKeyPin: "sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
                ),
                host: server.host, port: server.port
            )
            let prompter = ScriptedPrompter(trust: [.reject])
            var context = changed
            context.prompter = prompter
            await #expect(throws: RemoteError.hostKeyChanged) {
                _ = try await FTPProvider(profile: profile, context: context).connect()
            }
            guard case let .trust(request)? = await prompter.asked.first else {
                Issue.record("expected a trust question")
                return
            }
            #expect(request.reason == .changed(previousFingerprint: "OLD"))
        }

        @Test func wrongSavedPasswordAsksAgainAndRemembersTheNewOne() async throws {
            defer { temp.remove() }
            let profile = server.profile(.ftp)
            let prompter = ScriptedPrompter(passwords: [
                SecretAnswer(secret: "still-wrong", remember: true), SecretAnswer(
                    secret: server.password,
                    remember: true
                ),
            ])
            let context = try await server.context(
                folder: temp.url,
                prompter: prompter,
                savedPassword: "wrong",
                profile: profile
            )
            _ = try await FTPProvider(profile: profile, context: context).connect()
            #expect(await prompter.asked == [.password(failedBefore: true), .password(failedBefore: true)])
            #expect(try await context.secrets.secret(for: SecretKey(profileID: profile.id, kind: .password)) == server
                .password)
        }

        @Test func cancelledPasswordPrompt() async throws {
            defer { temp.remove() }
            let profile = server.profile(.ftp)
            let context = try await server.context(folder: temp.url, savedPassword: "wrong", profile: profile)
            await #expect(throws: RemoteError.cancelledByUser) {
                _ = try await FTPProvider(profile: profile, context: context).connect()
            }
        }
    }
}

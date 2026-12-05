import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
import VFSContract
@testable import Providers

/// The local wsgidav servers started by `Tests/Integration/servers.sh` (http and https).
struct WebDAVTestServer {
    let http: URL
    let https: URL
    let user: String
    let password: String

    static let current: WebDAVTestServer? = {
        let env = ProcessInfo.processInfo.environment
        guard env["DUALPANE_INTEGRATION"] == "1",
              let http = env["DUALPANE_IT_DAV_URL"].flatMap(URL.init(string:)),
              let https = env["DUALPANE_IT_DAVS_URL"].flatMap(URL.init(string:)),
              let user = env["DUALPANE_IT_DAV_USER"],
              let password = env["DUALPANE_IT_DAV_PASSWORD_FILE"]
                  .flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) })
        else { return nil }
        return WebDAVTestServer(http: http, https: https, user: user, password: password)
    }()

    func profile(secure: Bool) -> ConnectionProfile {
        let url = secure ? https : http
        return ConnectionProfile(
            name: "dav", kind: secure ? .webdavs : .webdav, host: url.host() ?? "", port: url.port, user: user
        )
    }

    struct Setup {
        let provider: WebDAVProvider
        let profile: ConnectionProfile
        let secrets: InMemorySecretStore
        let prompter: ScriptedPrompter
        let certificates: TrustedCertificateStore
    }

    /// A provider with the password saved and (for https) the certificate trusted, unless told otherwise.
    func setup(
        secure: Bool, folder: URL, savePassword: Bool = true, trusted: Bool = true,
        prompter: ScriptedPrompter = ScriptedPrompter()
    ) async throws -> Setup {
        let profile = profile(secure: secure)
        let secrets = InMemorySecretStore()
        if savePassword {
            try await secrets.setSecret(password, for: SecretKey(profileID: profile.id, kind: .password))
        }
        let certificates = TrustedCertificateStore(fileURL: folder.appending(path: "certs.json"))
        if secure, trusted, let pem = ProcessInfo.processInfo.environment["DUALPANE_IT_DAV_CERT"],
           let text = try? String(contentsOfFile: pem, encoding: .utf8),
           let certificate = CurlEasy.derFromPEM(text).flatMap(X509Certificate.init(der:))
        {
            try await certificates.trust(
                .init(certificateFingerprint: certificate.fingerprint, publicKeyPin: certificate.publicKeyPin),
                host: profile.host, port: profile.effectivePort
            )
        }
        let context = WebDAVConnectionContext(
            secrets: secrets, prompter: prompter, certificates: certificates, timeout: 10,
            spoolFolder: folder.appending(path: "spool")
        )
        return Setup(
            provider: WebDAVProvider(profile: profile, context: context, batchSize: 16), profile: profile,
            secrets: secrets, prompter: prompter, certificates: certificates
        )
    }
}

@Suite(.enabled(if: WebDAVTestServer.current != nil, "needs Tests/Integration/servers.sh and DUALPANE_INTEGRATION=1"))
struct WebDAVIntegrationTests {
    private let server: WebDAVTestServer
    private let temp: TempDirectory

    init() throws {
        server = try #require(WebDAVTestServer.current)
        temp = try TempDirectory()
    }

    private func withSandbox(secure: Bool, _ body: (WebDAVProvider, VFSPath) async throws -> Void) async throws {
        defer { temp.remove() }
        let provider = try await server.setup(secure: secure, folder: temp.url).provider
        let sandbox = try VFSPath("/run-\(UUID().uuidString.prefix(8))")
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

    private func expectContract(
        _ testCase: ProviderContract.Case,
        _ provider: WebDAVProvider,
        _ sandbox: VFSPath
    ) async throws {
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: sandbox)
        if case let .skipped(missing) = outcome {
            #expect(missing == [.trash], "only the Trash may be missing")
        }
    }

    @Test(arguments: ProviderContract.Case.allCases)
    func contractHTTP(_ testCase: ProviderContract.Case) async throws {
        try await withSandbox(secure: false) { try await expectContract(testCase, $0, $1) }
    }

    @Test(arguments: ProviderContract.Case.allCases)
    func contractHTTPS(_ testCase: ProviderContract.Case) async throws {
        try await withSandbox(secure: true) { try await expectContract(testCase, $0, $1) }
    }

    @Test func oddNamesRoundTrip() async throws {
        try await withSandbox(secure: false) { provider, sandbox in
            let folder = try sandbox.appending("Фото #1 & 50%")
            try await provider.makeDirectory(folder)
            let file = try folder.appending("a#b c+d=%20.txt")
            try await provider.writeAll(file, data: Data("x".utf8))
            #expect(try await provider.listAll(folder).map(\.name) == ["a#b c+d=%20.txt"])
            #expect(try await provider.readAll(file) == Data("x".utf8))
            let moved = try sandbox.appending("ü.txt")
            try await provider.move(file, to: moved)
            #expect(try await provider.readAll(moved) == Data("x".utf8))
        }
    }

    /// wsgidav decodes `Destination` before parsing it, so `a?b.txt` would be stored as `a`.
    /// The upload must fail loudly instead of reporting success.
    @Test func serverThatMangledTheNameIsAnError() async throws {
        try await withSandbox(secure: false) { provider, sandbox in
            let file = try sandbox.appending("a?b.txt")
            await #expect(throws: VFSError.self) { try await provider.writeAll(file, data: Data("x".utf8)) }
            await #expect(throws: VFSError.self) { _ = try await provider.stat(file) }
        }
    }

    @Test func largeFileAndRanges() async throws {
        try await withSandbox(secure: true) { provider, sandbox in
            let file = try sandbox.appending("big.bin")
            let payload = Data((0 ..< 3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let writer = try await provider.write(file, options: WriteOptions())
            for start in stride(from: 0, to: payload.count, by: 100_000) {
                try await writer.write(payload[start ..< min(start + 100_000, payload.count)])
            }
            try await writer.commit()
            #expect(try await provider.stat(file).size == Int64(payload.count))
            #expect(try await provider.readAll(file) == payload)
            #expect(try await provider.readAll(file, range: 2_999_990 ..< 3_000_000) == payload[2_999_990...])
            // Nothing left in the spool folder.
            let spool = temp.url.appending(path: "spool").path
            #expect(try FileManager.default.contentsOfDirectory(atPath: spool).isEmpty)
        }
    }

    @Test func missingPasswordIsAskedForAndSaved() async throws {
        defer { temp.remove() }
        let prompter = ScriptedPrompter(passwords: [SecretAnswer(secret: server.password, remember: true)])
        let setup = try await server.setup(secure: false, folder: temp.url, savePassword: false, prompter: prompter)
        _ = try await setup.provider.connect()
        await setup.provider.disconnect()
        #expect(await prompter.asked == [.password(failedBefore: false)])
        let key = SecretKey(profileID: setup.profile.id, kind: .password)
        #expect(try await setup.secrets.secret(for: key) == server.password)
    }

    @Test func wrongPasswordIsAskedAgainThenGivesUp() async throws {
        defer { temp.remove() }
        let prompter = ScriptedPrompter(passwords: [
            SecretAnswer(secret: "wrong", remember: true),
            SecretAnswer(secret: server.password, remember: false),
        ])
        let setup = try await server.setup(secure: false, folder: temp.url, savePassword: false, prompter: prompter)
        _ = try await setup.provider.connect()
        await setup.provider.disconnect()
        #expect(await prompter.asked == [.password(failedBefore: false), .password(failedBefore: true)])
        // "Remember" was ticked only on the wrong one: nothing is saved.
        #expect(try await setup.secrets.secret(for: SecretKey(profileID: setup.profile.id, kind: .password)) == nil)

        let stubborn = ScriptedPrompter(passwords: [SecretAnswer(secret: "a", remember: false)])
        let failing = try await server.setup(secure: false, folder: temp.url, savePassword: false, prompter: stubborn)
        await #expect(throws: RemoteError.cancelledByUser) { _ = try await failing.provider.connect() }
    }

    @Test func untrustedCertificateIsAskedAboutBeforeThePassword() async throws {
        defer { temp.remove() }
        let prompter = ScriptedPrompter(trust: [.acceptAndSave])
        let setup = try await server.setup(secure: true, folder: temp.url, trusted: false, prompter: prompter)
        _ = try await setup.provider.connect()
        await setup.provider.disconnect()
        let asked = await prompter.asked
        #expect(asked.count == 1)
        guard case let .trust(request)? = asked.first else {
            Issue.record("expected a trust question, got \(asked)")
            return
        }
        #expect(request.algorithm == "X.509")
        let saved = await setup.certificates.entry(host: setup.profile.host, port: setup.profile.effectivePort)
        #expect(saved?.certificateFingerprint == request.fingerprint)

        let rejecting = try await server.setup(
            secure: true, folder: temp.url.appending(path: "other"), trusted: false,
            prompter: ScriptedPrompter(trust: [.reject])
        )
        await #expect(throws: RemoteError.serverNotTrusted) { _ = try await rejecting.provider.connect() }
    }
}

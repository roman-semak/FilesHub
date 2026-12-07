import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

/// The real server on a loopback port, driven by URLSession.
struct ServerEndToEndTests {
    private func request(
        _ method: String,
        _ url: URL,
        auth: Bool = true,
        headers: [String: String] = [:]
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if auth {
            request.setValue(TestHTTP.basic, forHTTPHeaderField: "Authorization")
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private func status(_ response: URLResponse) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    @Test func browseUploadDownloadOverLoopback() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let server = WebDAVServer(
            provider: provider,
            root: .root,
            volumeName: "My Vol",
            credentials: TestHTTP.credentials
        )
        let base = try await server.start()
        defer { Task { await server.stop() } }
        #expect(base.host() == "127.0.0.1")
        #expect(base.path(percentEncoded: true) == "/My%20Vol/")
        #expect(base.user() == nil)
        let session = URLSession(configuration: .ephemeral)

        let (listing, listed) = try await session.data(for: request(
            "PROPFIND",
            base.appending(path: "docs/"),
            headers: ["Depth": "1"]
        ))
        #expect(status(listed) == 207)
        #expect(String(bytes: listing, encoding: .utf8)?.contains("/My%20Vol/docs/a%20b.txt") == true)

        let target = base.appending(path: "docs/upload Ü.bin")
        let payload = Data((0 ..< 300_000).map { UInt8($0 % 251) })
        let (_, uploaded) = try await session.upload(for: request("PUT", target), from: payload)
        #expect(status(uploaded) == 201)
        #expect(try await provider.readAll(VFSPath("/docs/upload Ü.bin")) == payload)

        let (range, ranged) = try await session.data(for: request("GET", target, headers: ["Range": "bytes=1000-1999"]))
        #expect(status(ranged) == 206)
        #expect(range == payload[1000 ..< 2000])

        let (_, unauthorized) = try await session.data(for: request("GET", target, auth: false))
        #expect(status(unauthorized) == 401)
    }

    @Test func digestThroughURLSessionChallenge() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let server = WebDAVServer(provider: provider, root: .root, volumeName: "Vol", credentials: TestHTTP.credentials)
        let base = try await server.start()
        defer { Task { await server.stop() } }
        let delegate = CredentialDelegate(credentials: TestHTTP.credentials)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        let (data, response) = try await session.data(for: request(
            "GET",
            base.appending(path: "docs/a b.txt"),
            auth: false
        ))
        #expect(status(response) == 200)
        #expect(data == Data("hello world".utf8))
        #expect(delegate.methods.contains(NSURLAuthenticationMethodHTTPDigest))
    }

    @Test func stopClosesTheServer() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let server = WebDAVServer(provider: provider, root: .root, volumeName: "Vol", credentials: TestHTTP.credentials)
        let base = try await server.start()
        await server.stop()
        #expect(await server.url == nil)
        var request = request("OPTIONS", base)
        request.timeoutInterval = 2
        await #expect(throws: (any Error).self) {
            _ = try await URLSession(configuration: .ephemeral).data(for: request)
        }
    }
}

/// Answers HTTP auth challenges with fixed credentials and notes which schemes were offered.
private final class CredentialDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // `@unchecked Sendable`: `methods` is only touched under `lock`.
    private let credentials: MountCredentials
    private let lock = NSLock()
    private var seen: [String] = []

    init(credentials: MountCredentials) {
        self.credentials = credentials
    }

    var methods: [String] {
        lock.withLock { seen }
    }

    func urlSession(
        _: URLSession, task _: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        lock.withLock { seen.append(challenge.protectionSpace.authenticationMethod) }
        guard challenge.previousFailureCount == 0 else { return (.cancelAuthenticationChallenge, nil) }
        return (
            .useCredential,
            URLCredential(user: credentials.user, password: credentials.password, persistence: .none)
        )
    }
}

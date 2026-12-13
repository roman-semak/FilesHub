import ConnectionsTestSupport
import Foundation
import Testing
@testable import Plugins

/// `dualpane.fetch` on the Swift side: redirects, secrets, sizes, time limits (ADR 0019).
struct FetcherTests {
    private static func manifest() throws -> PluginManifest {
        let json = """
        {"id": "net", "name": "Net", "version": "1", "apiVersion": 1, "permissions": ["network"],
         "hosts": ["api.example.com", "cdn.example.com"],
         "secrets": [{"id": "token", "title": "Token", "hosts": ["api.example.com"]}],
         "providers": [{"id": "fs", "title": "FS"}]}
        """
        return try PluginManifest.decode(Data(json.utf8))
    }

    private func fetcher(
        _ transport: ScriptedTransport, token: String? = "s3cr3t", limits: PluginLimits = ProviderFixture.limits
    ) async throws -> PluginFetcher {
        let store = InMemorySecretStore()
        let manifest = try Self.manifest()
        let vault = PluginSecretVault(store: store, manifest: manifest)
        if let token {
            try await vault.set(token, for: "token")
        }
        return PluginFetcher(manifest: manifest, transport: transport, secrets: vault, limits: limits)
    }

    private static func redirect(_ status: Int, to location: String) -> PluginHTTPResponse {
        PluginHTTPResponse(status: status, headers: ["Location": location])
    }

    @Test func fillsInSecretsOnlyInsideSwift() async throws {
        let transport = ScriptedTransport { _ in PluginHTTPResponse(status: 200, headers: ["Set-Cookie": "a=b"]) }
        let answer = try await fetcher(transport).fetch(PluginFetchRequest(
            url: "https://api.example.com/x", method: "post",
            headers: ["Authorization": "Bearer {{secret:token}}"], body: .text("token={{secret:token}}")
        ))
        let sent = try #require(transport.requests.first)
        #expect(sent.method == "POST")
        #expect(sent.headers["Authorization"] == "Bearer s3cr3t")
        #expect(sent.body == Data("token=s3cr3t".utf8))
        #expect(answer.response.headers["set-cookie"] == nil, "cookies never reach the script")
    }

    @Test(arguments: [
        (
            PluginFetchRequest(url: "https://cdn.example.com/x", headers: ["A": "{{secret:token}}"]),
            PluginNetworkError.secretNotAllowed(secret: "token", host: "cdn.example.com")
        ),
        (PluginFetchRequest(url: "https://api.example.com/x?t={{secret:token}}"), .secretInURL),
        (
            PluginFetchRequest(url: "https://api.example.com/x", headers: ["A": "{{secret:other}}"]),
            .undeclaredSecret("other")
        ),
        (
            PluginFetchRequest(url: "https://api.example.com/x", headers: ["A": "{{secret:to ken}}"]),
            .invalidRequest("malformed secret placeholder")
        ),
        (
            PluginFetchRequest(url: "https://api.example.com/x", headers: ["Cookie": "a=b"]),
            .invalidRequest("header Cookie")
        ),
        (
            PluginFetchRequest(url: "https://api.example.com/x", headers: ["Host": "evil.example"]),
            .invalidRequest("header Host")
        ),
        (
            PluginFetchRequest(url: "https://api.example.com/x", headers: ["A": "x\r\nB: y"]),
            .invalidRequest("value of A")
        ),
        (PluginFetchRequest(url: "https://api.example.com/x", method: "CONNECT"), .invalidRequest("method CONNECT")),
        (PluginFetchRequest(url: "http://api.example.com/x"), .insecureScheme("http")),
    ])
    func refusesBadRequestsBeforeSending(request: PluginFetchRequest, expected: PluginNetworkError) async throws {
        let transport = ScriptedTransport { _ in PluginHTTPResponse(status: 200) }
        await #expect(throws: expected) { try await fetcher(transport).fetch(request) }
        #expect(transport.requests.isEmpty, "nothing may be sent")
    }

    @Test func aMissingSecretFailsTheRequest() async throws {
        let transport = ScriptedTransport { _ in PluginHTTPResponse(status: 200) }
        let request = PluginFetchRequest(url: "https://api.example.com/x", headers: ["A": "{{secret:token}}"])
        await #expect(throws: PluginNetworkError.secretMissing("token")) {
            try await fetcher(transport, token: nil).fetch(request)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func secretsWithLineBreaksAreRefused() async throws {
        let transport = ScriptedTransport { _ in PluginHTTPResponse(status: 200) }
        let request = PluginFetchRequest(url: "https://api.example.com/x", headers: ["A": "{{secret:token}}"])
        await #expect(throws: PluginNetworkError.invalidRequest("value of A")) {
            try await fetcher(transport, token: "x\r\nEvil: 1").fetch(request)
        }
    }

    @Test(arguments: [
        ("https://evil.example/steal", PluginNetworkError.hostNotAllowed("evil.example")),
        ("http://api.example.com/plain", .insecureScheme("http")),
        ("https://api.example.com:444/other-port", .hostNotAllowed("api.example.com:444")),
        ("https://user@api.example.com/x", .credentialsInURL),
        ("https://localhost/x", .hostNotAllowed("localhost")),
    ])
    func checksEveryRedirect(location: String, expected: PluginNetworkError) async throws {
        let transport = ScriptedTransport { _ in Self.redirect(302, to: location) }
        await #expect(throws: expected) {
            try await fetcher(transport).fetch(PluginFetchRequest(url: "https://api.example.com/start"))
        }
        #expect(transport.requests.count == 1, "the forbidden target is never contacted")
    }

    @Test func aSecretIsNotCarriedToAnotherAllowedHost() async throws {
        let transport = ScriptedTransport { request in
            request.url.host() == "api.example.com" ? Self.redirect(307, to: "https://cdn.example.com/blob")
                : PluginHTTPResponse(status: 200)
        }
        let request = PluginFetchRequest(
            url: "https://api.example.com/x",
            headers: ["Authorization": "{{secret:token}}"]
        )
        await #expect(throws: PluginNetworkError.secretNotAllowed(secret: "token", host: "cdn.example.com")) {
            try await fetcher(transport).fetch(request)
        }
        #expect(transport.requests.map { $0.url.host() } == ["api.example.com"])
    }

    @Test func followsAllowedRedirectsLikeABrowser() async throws {
        let transport = ScriptedTransport { request in
            switch request.url.path() {
            case "/a": Self.redirect(303, to: "/b")
            case "/b": Self.redirect(308, to: "https://cdn.example.com/c")
            default: PluginHTTPResponse(status: 200, body: Data("done".utf8))
            }
        }
        let answer = try await fetcher(transport).fetch(PluginFetchRequest(
            url: "https://api.example.com/a", method: "POST", headers: ["Content-Type": "text/plain"], body: .text("x")
        ))
        #expect(answer.response.body == Data("done".utf8))
        #expect(answer.url.absoluteString == "https://cdn.example.com/c")
        #expect(transport.requests.map(\.method) == ["POST", "GET", "GET"], "303 turns into a GET")
        #expect(transport.requests[1].body == nil)
        #expect(transport.requests[1].headers["Content-Type"] == nil)
    }

    @Test func manualRedirectsReturnTheResponse() async throws {
        let transport = ScriptedTransport { _ in Self.redirect(302, to: "https://evil.example/") }
        let answer = try await fetcher(transport).fetch(
            PluginFetchRequest(url: "https://api.example.com/x", followsRedirects: false)
        )
        #expect(answer.response.status == 302)
        #expect(transport.requests.count == 1)
    }

    @Test func stopsAfterTooManyRedirects() async throws {
        let transport = ScriptedTransport { _ in Self.redirect(302, to: "/again") }
        await #expect(throws: PluginNetworkError.tooManyRedirects) {
            try await fetcher(transport).fetch(PluginFetchRequest(url: "https://api.example.com/x"))
        }
        #expect(transport.requests.count == ProviderFixture.limits.maxRedirects + 1)
    }

    @Test func boundsBodies() async throws {
        var limits = ProviderFixture.limits
        limits.maxRequestBytes = 10
        limits.maxResponseBytes = 10
        let transport = ScriptedTransport { _ in PluginHTTPResponse(status: 200, body: Data(count: 11)) }
        let fetcher = try await fetcher(transport, limits: limits)
        await #expect(throws: PluginNetworkError.requestTooLarge(10)) {
            try await fetcher.fetch(PluginFetchRequest(url: "https://api.example.com/x", body: .bytes(Data(count: 11))))
        }
        await #expect(throws: PluginNetworkError.responseTooLarge(10)) {
            try await fetcher.fetch(PluginFetchRequest(url: "https://api.example.com/x"))
        }
    }

    @Test func timesOut() async throws {
        var limits = ProviderFixture.limits
        limits.fetchTimeout = .milliseconds(100)
        let transport = ScriptedTransport { _ in
            try await Task.sleep(for: .seconds(30))
            return PluginHTTPResponse(status: 200)
        }
        let started = ContinuousClock.now
        await #expect(throws: PluginNetworkError.timedOut) {
            try await fetcher(transport, limits: limits).fetch(PluginFetchRequest(url: "https://api.example.com/x"))
        }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func cancellationStopsTheRequest() async throws {
        let transport = ScriptedTransport { _ in
            try await Task.sleep(for: .seconds(30))
            return PluginHTTPResponse(status: 200)
        }
        let fetcher = try await fetcher(transport)
        let task = Task { try await fetcher.fetch(PluginFetchRequest(url: "https://api.example.com/x")) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: PluginNetworkError.cancelled) { try await task.value }
    }

    @Test func secretsAreScopedToTheirPlugin() async throws {
        let store = InMemorySecretStore()
        let mine = try PluginSecretVault(store: store, manifest: Self.manifest())
        try await mine.set("value", for: "token")
        let other = try PluginManifest.decode(Data("""
        {"id": "other", "name": "O", "version": "1", "apiVersion": 1, "permissions": ["network"],
         "hosts": ["api.example.com"], "secrets": [{"id": "token", "title": "T", "hosts": ["api.example.com"]}],
         "providers": [{"id": "fs", "title": "FS"}]}
        """.utf8))
        #expect(try await PluginSecretVault(store: store, manifest: other).value(of: "token") == nil)
        #expect(try await mine.value(of: "undeclared") == nil)
        let accounts = await store.all.keys.map(\.account)
        #expect(accounts.allSatisfy { !$0.contains("net") && !$0.contains("token") }, "accounts reveal no ids")
    }
}

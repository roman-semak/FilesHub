import ConnectionsTestSupport
import Foundation
import os
import Testing
@testable import Connections

/// A browser that "signs in" by answering with the redirect a service would send.
final class FakeBrowser: OAuthBrowser {
    enum Answer: Sendable {
        case code(String)
        case wrongState
        case denied
        case closed
    }

    private let answers: OSAllocatedUnfairLock<[Answer]>
    private let opened = OSAllocatedUnfairLock(initialState: [URL]())

    init(_ answers: [Answer]) {
        self.answers = OSAllocatedUnfairLock(initialState: answers)
    }

    var openedURLs: [URL] {
        opened.withLock { $0 }
    }

    func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
        opened.withLock { $0.append(url) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = items.first { $0.name == "state" }?.value ?? ""
        let answer = answers.withLock { $0.isEmpty ? Answer.closed : $0.removeFirst() }
        let query = switch answer {
        case let .code(code): "code=\(code)&state=\(state)"
        case .wrongState: "code=x&state=forged"
        case .denied: "error=access_denied&state=\(state)"
        case .closed: throw OAuthError.cancelled
        }
        return try #require(URL(string: "\(callbackScheme)://oauth?\(query)"))
    }
}

/// A clock the test moves forward.
final class TestClock: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date {
        value.withLock { $0 }
    }

    func advance(_ seconds: TimeInterval) {
        value.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

struct OAuthSessionTests {
    private let profileID = UUID()

    /// RFC 7636, appendix B.
    @Test func pkceMatchesTheRFCExample() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(pkce.method == "S256")
        let random = PKCE()
        #expect(random.verifier.count == 43)
        #expect(random.verifier != PKCE().verifier)
        #expect(!random.verifier.contains { "+/=".contains($0) })
    }

    private func configuration(_ server: StubHTTP) -> OAuthConfiguration {
        OAuthConfiguration(
            authorizationEndpoint: server.url("/authorize"), tokenEndpoint: server.url("/token"),
            clientID: "client id", redirectURI: URL(string: "dualpane://oauth")!,
            scopes: ["files.read", "files.write"], extraParameters: ["token_access_type": "offline"]
        )
    }

    private func session(
        _ server: StubHTTP, browser: FakeBrowser?, secrets: InMemorySecretStore, clock: TestClock = TestClock()
    ) -> OAuthSession {
        OAuthSession(
            configuration: configuration(server), profileID: profileID, secrets: secrets, browser: browser,
            http: server.session, now: { clock.now }
        )
    }

    private var tokenKey: SecretKey {
        SecretKey(profileID: profileID, kind: .oauthToken)
    }

    /// A token endpoint that hands out numbered access tokens and checks the grants it gets.
    private static func tokenServer(
        refreshError: String? = nil, rotate: Bool = false, apiStatus: @escaping @Sendable (String) -> Int = { _ in 200 }
    ) -> StubHTTP {
        let issued = OSAllocatedUnfairLock(initialState: 0)
        return StubHTTP { request, body in
            let text = String(bytes: body, encoding: .utf8) ?? ""
            if request.url?.path() == "/api" {
                let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
                return StubResponse(status: apiStatus(token), body: #"{"ok":true}"#)
            }
            if text.contains("grant_type=refresh_token"), let refreshError {
                return StubResponse(
                    status: 400,
                    body: #"{"error":"\#(refreshError)","error_description":"Token has been expired or revoked."}"#
                )
            }
            let number = issued.withLock { count in
                count += 1
                return count
            }
            let refresh = text
                .contains("grant_type=authorization_code") || rotate ? #","refresh_token":"refresh-\#(number)""# : ""
            return StubResponse(
                status: 200,
                body: #"{"access_token":"access-\#(number)","expires_in":3600,"token_type":"Bearer"\#(refresh)}"#
            )
        }
    }

    @Test func authorizationURLCarriesPKCEAndState() throws {
        let server = StubHTTP { _, _ in StubResponse(status: 500) }
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = try #require(configuration(server).authorizationURL(state: "s1", pkce: pkce))
        let items = Dictionary(
            uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") }
        )
        #expect(items == [
            "response_type": "code", "client_id": "client id", "redirect_uri": "dualpane://oauth", "state": "s1",
            "code_challenge": pkce.challenge, "code_challenge_method": "S256", "scope": "files.read files.write",
            "token_access_type": "offline",
        ])
    }

    @Test func signInExchangesTheCodeAndSavesOnlyTheRefreshToken() async throws {
        let server = Self.tokenServer()
        let secrets = InMemorySecretStore()
        let browser = FakeBrowser([.code("the-code")])
        let session = session(server, browser: browser, secrets: secrets)
        try await session.signIn()
        #expect(try await secrets.secret(for: tokenKey) == "refresh-1")
        #expect(await secrets.all.count == 1)
        #expect(try await session.validAccessToken() == "access-1")

        let exchange = try #require(server.received.first)
        #expect(exchange.request.httpMethod == "POST")
        #expect(exchange.body.contains("grant_type=authorization_code"))
        #expect(exchange.body.contains("code=the-code"))
        #expect(exchange.body.contains("code_verifier="))
        #expect(exchange.body.contains("client_id=client%20id"))
        // The verifier sent matches the challenge the browser saw.
        let opened = try #require(browser.openedURLs.first)
        let challenge = try #require(
            URLComponents(url: opened, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "code_challenge" }?.value
        )
        let verifier = try #require(exchange.body.split(separator: "&").first { $0.hasPrefix("code_verifier=") })
            .dropFirst("code_verifier=".count)
        #expect(PKCE(verifier: String(verifier)).challenge == challenge)
    }

    @Test func forgedOrDeniedRedirectsAreRefused() async throws {
        let server = Self.tokenServer()
        let secrets = InMemorySecretStore()
        await #expect(throws: OAuthError.stateMismatch) {
            try await session(server, browser: FakeBrowser([.wrongState]), secrets: secrets).signIn()
        }
        await #expect(throws: OAuthError.cancelled) {
            try await session(server, browser: FakeBrowser([.denied]), secrets: secrets).signIn()
        }
        await #expect(throws: OAuthError.cancelled) {
            try await session(server, browser: FakeBrowser([.closed]), secrets: secrets).signIn()
        }
        #expect(server.received.isEmpty, "no code may be exchanged")
        #expect(await secrets.all.isEmpty)
    }

    @Test func expiredAccessTokenIsRefreshedOnce() async throws {
        let server = Self.tokenServer()
        let secrets = InMemorySecretStore([tokenKey: "saved-refresh"])
        let clock = TestClock()
        let session = session(server, browser: nil, secrets: secrets, clock: clock)
        #expect(try await session.validAccessToken() == "access-1")
        #expect(try await session.validAccessToken() == "access-1")
        clock.advance(3600 - 30) // inside the safety margin
        // Many requests at once share one refresh.
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0 ..< 8 {
                group.addTask { try await session.validAccessToken() }
            }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(tokens == ["access-2"])
        #expect(server.received.count == 2)
        #expect(server.received.allSatisfy { $0.body.contains("refresh_token=saved-refresh") })
        // The service didn't rotate it: the saved one stays.
        #expect(try await secrets.secret(for: tokenKey) == "saved-refresh")
    }

    @Test func rotatedRefreshTokenReplacesTheSavedOne() async throws {
        let server = Self.tokenServer(rotate: true)
        let secrets = InMemorySecretStore([tokenKey: "old"])
        _ = try await session(server, browser: nil, secrets: secrets).validAccessToken()
        #expect(try await secrets.secret(for: tokenKey) == "refresh-1")
    }

    @Test func unauthorizedRequestRefreshesAndRetriesOnce() async throws {
        // The first access token was revoked early; the second works.
        let server = Self.tokenServer(apiStatus: { $0 == "Bearer access-1" ? 401 : 200 })
        let session = session(server, browser: nil, secrets: InMemorySecretStore([tokenKey: "r"]))
        let (_, response) = try await session.send(URLRequest(url: server.url("/api")))
        #expect(response.statusCode == 200)
        let api = server.received.filter { $0.request.url?.path() == "/api" }
        #expect(api.map { $0.request.value(forHTTPHeaderField: "Authorization") } == [
            "Bearer access-1",
            "Bearer access-2",
        ])

        // A server that keeps saying 401: one retry, then the 401 goes back to the caller.
        let stubborn = Self.tokenServer(apiStatus: { _ in 401 })
        let other = self.session(stubborn, browser: nil, secrets: InMemorySecretStore([tokenKey: "r"]))
        let (_, refused) = try await other.send(URLRequest(url: stubborn.url("/api")))
        #expect(refused.statusCode == 401)
        #expect(stubborn.received.count(where: { $0.request.url?.path() == "/api" }) == 2)
    }

    @Test func revokedRefreshTokenAsksToSignInAgain() async throws {
        let server = Self.tokenServer(refreshError: "invalid_grant")
        let secrets = InMemorySecretStore([tokenKey: "revoked"])
        let browser = FakeBrowser([.code("fresh-code")])
        let session = session(server, browser: browser, secrets: secrets)
        #expect(try await session.validAccessToken() == "access-1")
        #expect(browser.openedURLs.count == 1)
        #expect(try await secrets.secret(for: tokenKey) == "refresh-1")

        let headless = self.session(
            Self.tokenServer(refreshError: "invalid_grant"), browser: nil, secrets: InMemorySecretStore([tokenKey: "x"])
        )
        await #expect(throws: OAuthError.reauthorizationRequired) { _ = try await headless.validAccessToken() }
    }

    @Test func otherServiceErrorsArePassedOn() async throws {
        let server = Self.tokenServer(refreshError: "invalid_client")
        let secrets = InMemorySecretStore([tokenKey: "r"])
        await #expect(throws: OAuthError.service(
            code: "invalid_client",
            description: "Token has been expired or revoked."
        )) {
            _ = try await session(server, browser: FakeBrowser([]), secrets: secrets).validAccessToken()
        }
        // Not a revoked grant: the saved token is kept.
        #expect(try await secrets.secret(for: tokenKey) == "r")
    }

    @Test func signOutForgetsTheToken() async throws {
        let server = Self.tokenServer()
        let secrets = InMemorySecretStore([tokenKey: "r"])
        let session = session(server, browser: nil, secrets: secrets)
        #expect(await session.isSignedIn())
        try await session.signOut()
        #expect(await !session.isSignedIn())
        #expect(await secrets.all.isEmpty)
    }

    @Test func formEncodingEscapesEverythingButUnreserved() {
        #expect(OAuthSession.formEncoded(["b": "a b&c=d/é", "a": "x"]) == "a=x&b=a%20b%26c%3Dd%2F%C3%A9")
    }
}

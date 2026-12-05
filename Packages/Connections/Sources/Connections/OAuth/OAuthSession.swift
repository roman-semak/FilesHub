import Foundation
import os

/// Signed-in access to one OAuth service for one saved connection.
///
/// - The refresh token lives in the ``SecretStore`` (the Keychain); the access token only in memory.
/// - ``send(_:)`` adds the access token, refreshes it when it expires, and on a `401` refreshes and
///   retries once (tokens can be revoked early).
/// - When the refresh token itself is rejected (`invalid_grant`), the user is asked to sign in
///   again through the browser, if one was given; otherwise ``OAuthError/reauthorizationRequired``.
///
/// An actor, so concurrent requests that find an expired token share one refresh.
public actor OAuthSession {
    private static let logger = Logger(subsystem: "app.dualpane", category: "oauth")
    /// Refresh this long before the reported expiry, so a request never starts with a dying token.
    private static let expiryMargin: TimeInterval = 60

    private let configuration: OAuthConfiguration
    private let secretKey: SecretKey
    private let secrets: any SecretStore
    private let browser: (any OAuthBrowser)?
    private let http: URLSession
    private let now: @Sendable () -> Date
    private var accessToken: String?
    private var expiry: Date?
    private var refreshing: Task<String, any Error>?

    /// Creates a session for the connection `profileID`.
    /// - Parameter browser: shows the sign-in page; `nil` means never interactive.
    /// - Parameter http: the session for token and API requests (tests pass a stubbed one).
    public init(
        configuration: OAuthConfiguration,
        profileID: UUID,
        secrets: any SecretStore,
        browser: (any OAuthBrowser)?,
        http: URLSession = .shared,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.configuration = configuration
        secretKey = SecretKey(profileID: profileID, kind: .oauthToken)
        self.secrets = secrets
        self.browser = browser
        self.http = http
        self.now = now
    }

    // MARK: Signing in and out

    /// Whether a refresh token is saved.
    public func isSignedIn() async -> Bool {
        await (try? secrets.secret(for: secretKey)) != nil
    }

    /// Shows the sign-in page, exchanges the code and saves the refresh token.
    public func signIn() async throws {
        guard let browser else { throw OAuthError.reauthorizationRequired }
        let pkce = PKCE()
        let state = PKCE.randomToken(bytes: 16)
        guard let url = configuration.authorizationURL(state: state, pkce: pkce) else {
            throw OAuthError.invalidResponse("authorization URL")
        }
        let redirect = try await browser.authorize(url, callbackScheme: configuration.callbackScheme)
        let code = try Self.code(from: redirect, state: state)
        let tokens = try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": configuration.redirectURI.absoluteString,
            "client_id": configuration.clientID,
            "code_verifier": pkce.verifier,
        ])
        guard let refresh = tokens.refreshToken else {
            throw OAuthError.invalidResponse("no refresh token")
        }
        try await secrets.setSecret(refresh, for: secretKey)
        store(tokens)
    }

    /// Forgets the tokens (the service keeps its grant until the user revokes it there).
    public func signOut() async throws {
        accessToken = nil
        expiry = nil
        try await secrets.removeSecret(for: secretKey)
    }

    /// The `code` of a redirect, after checking its `state`.
    static func code(from redirect: URL, state: String) throws -> String {
        let items = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard value("state") == state else { throw OAuthError.stateMismatch }
        if let error = value("error") {
            throw error == "access_denied" ? OAuthError.cancelled
                : OAuthError.service(code: error, description: value("error_description"))
        }
        guard let code = value("code"), !code.isEmpty else { throw OAuthError.invalidResponse("no code") }
        return code
    }

    // MARK: Tokens

    /// A valid access token, refreshed (or signed in again) when needed.
    public func validAccessToken() async throws -> String {
        if let accessToken, let expiry, expiry > now().addingTimeInterval(Self.expiryMargin) {
            return accessToken
        }
        return try await refresh()
    }

    /// Gets a new access token with the refresh token. Concurrent callers share one request.
    private func refresh() async throws -> String {
        if let refreshing {
            return try await refreshing.value
        }
        let task = Task { try await performRefresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        guard let refreshToken = try await secrets.secret(for: secretKey) else {
            try await signIn()
            return try currentToken()
        }
        do {
            let tokens = try await tokenRequest([
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": configuration.clientID,
            ])
            if let rotated = tokens.refreshToken, rotated != refreshToken {
                // Some services (Dropbox can, Google may) hand out a new refresh token; the old one dies.
                try await secrets.setSecret(rotated, for: secretKey)
            }
            store(tokens)
            return try currentToken()
        } catch OAuthError.service(code: "invalid_grant", _) {
            Self.logger.notice("The saved sign-in was rejected; signing in again")
            try? await secrets.removeSecret(for: secretKey)
            try await signIn()
            return try currentToken()
        }
    }

    private func currentToken() throws -> String {
        guard let accessToken else { throw OAuthError.invalidResponse("no access token") }
        return accessToken
    }

    private func store(_ tokens: TokenResponse) {
        accessToken = tokens.accessToken
        // No expiry given: assume an hour, the usual lifetime; a 401 refreshes earlier anyway.
        expiry = now().addingTimeInterval(TimeInterval(tokens.expiresIn ?? 3600))
    }

    /// Forgets the access token so the next request refreshes it.
    private func invalidateAccessToken() {
        accessToken = nil
        expiry = nil
    }

    // MARK: Requests

    /// Sends `request` with the access token. A `401` refreshes the token and retries once.
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let first = try await send(request, token: validAccessToken())
        guard first.1.statusCode == 401 else { return first }
        invalidateAccessToken()
        return try await send(request, token: refresh())
    }

    private func send(_ request: URLRequest, token: String) async throws -> (Data, HTTPURLResponse) {
        var authorized = request
        authorized.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.data(for: authorized)
        guard let http = response as? HTTPURLResponse else { throw OAuthError.invalidResponse("not HTTP") }
        return (data, http)
    }

    private func tokenRequest(_ form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: configuration.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.formEncoded(form).utf8)
        let (data, response) = try await http.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200 ..< 300).contains(status), let tokens = try? JSONDecoder().decode(TokenResponse.self, from: data) {
            return tokens
        }
        if let error = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
            throw OAuthError.service(code: error.error, description: error.errorDescription)
        }
        throw OAuthError.invalidResponse("token endpoint answered HTTP \(status)")
    }

    /// `application/x-www-form-urlencoded`, keys sorted so requests are reproducible.
    static func formEncoded(_ form: [String: String]) -> String {
        let unreserved =
            CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return form.sorted { $0.key < $1.key }.map { key, value in
            let encode = { (text: String) in text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text }
            return "\(encode(key))=\(encode(value))"
        }.joined(separator: "&")
    }
}

/// What a token endpoint answers on success (RFC 6749 §5.1).
private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

/// What a token endpoint answers on failure (RFC 6749 §5.2).
private struct ErrorResponse: Decodable {
    let error: String
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}

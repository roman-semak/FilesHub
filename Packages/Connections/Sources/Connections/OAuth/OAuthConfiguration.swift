import Foundation

/// One OAuth service (Google Drive, Dropbox): its endpoints and this app's registration.
/// Holds no secret: desktop apps use PKCE instead of a client secret (ADR 0013).
public struct OAuthConfiguration: Sendable, Hashable {
    /// Where the user signs in, e.g. `https://accounts.google.com/o/oauth2/v2/auth`.
    public var authorizationEndpoint: URL
    /// Where codes and refresh tokens are exchanged for access tokens.
    public var tokenEndpoint: URL
    /// This app's public client id.
    public var clientID: String
    /// The redirect URI registered with the service.
    public var redirectURI: URL
    /// Scopes to ask for.
    public var scopes: [String]
    /// Extra authorization parameters, e.g. `access_type=offline` for Google.
    public var extraParameters: [String: String]

    /// Creates a configuration.
    public init(
        authorizationEndpoint: URL,
        tokenEndpoint: URL,
        clientID: String,
        redirectURI: URL,
        scopes: [String],
        extraParameters: [String: String] = [:]
    ) {
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.scopes = scopes
        self.extraParameters = extraParameters
    }

    /// The custom scheme the browser hands back to the app, e.g. `dualpane`.
    public var callbackScheme: String {
        redirectURI.scheme ?? ""
    }

    /// The URL that opens the sign-in page.
    public func authorizationURL(state: String, pkce: PKCE) -> URL? {
        guard var components = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = components.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
        ]
        if !scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " ")))
        }
        items += extraParameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        components.queryItems = items
        return components.url
    }
}

/// Shows the sign-in page and returns the redirect URL the service sent back.
/// The app implements it with `ASWebAuthenticationSession`; tests with a fake.
public protocol OAuthBrowser: Sendable {
    /// Opens `url` and waits for a redirect to `callbackScheme`. Throws ``OAuthError/cancelled``
    /// when the user closes the window.
    func authorize(_ url: URL, callbackScheme: String) async throws -> URL
}

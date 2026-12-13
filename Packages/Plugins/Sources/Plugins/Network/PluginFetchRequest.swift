import Foundation

/// What a script passed to `dualpane.fetch(url, options)`, before any check. It may contain
/// `{{secret:<id>}}` placeholders, which only ``PluginFetcher`` fills in.
public struct PluginFetchRequest: Sendable, Equatable {
    /// A request body.
    public enum Body: Sendable, Equatable {
        /// Text, sent as UTF-8. Secret placeholders in it are filled in.
        case text(String)
        /// Bytes, sent as they are.
        case bytes(Data)
    }

    /// The URL as the script wrote it.
    public var url: String
    /// The method (`GET` by default).
    public var method: String
    /// Header fields.
    public var headers: [String: String]
    /// The body, if any.
    public var body: Body?
    /// Whether redirects are followed (`redirect: "manual"` returns them to the script).
    public var followsRedirects: Bool

    /// Creates a request.
    public init(
        url: String, method: String = "GET", headers: [String: String] = [:], body: Body? = nil,
        followsRedirects: Bool = true
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.followsRedirects = followsRedirects
    }
}

/// What `fetch` resolves with: the final response and the URL it came from.
public struct PluginFetchResponse: Sendable {
    /// The response, without `Set-Cookie` headers.
    public var response: PluginHTTPResponse
    /// The URL of the last hop.
    public var url: URL
}

/// Gives the fetcher the value of one of the plugin's own secrets. It is bound to one plugin when
/// it is made, so a plugin can't name another plugin's secrets.
public protocol PluginSecretSource: Sendable {
    /// The secret's value, or `nil` if the user hasn't set it.
    func value(of secretID: String) async throws -> String?
}

/// A source with no secrets.
public struct NoPluginSecrets: PluginSecretSource {
    /// Creates the source.
    public init() {}

    public func value(of _: String) async throws -> String? {
        nil
    }
}

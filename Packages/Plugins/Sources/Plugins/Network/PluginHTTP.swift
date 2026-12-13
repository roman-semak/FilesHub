import Foundation

/// One HTTP request, ready to send: the URL is already checked against the allow-list and secrets
/// are filled in. It carries secrets, so it is never logged.
public struct PluginHTTPRequest: Sendable {
    /// The URL (always `https`, always an allowed host).
    public var url: URL
    /// The method, uppercase.
    public var method: String
    /// Header fields.
    public var headers: [String: String]
    /// The body, if any.
    public var body: Data?
    /// How long this one exchange may take.
    public var timeout: Duration

    /// Creates a request.
    public init(url: URL, method: String, headers: [String: String] = [:], body: Data? = nil, timeout: Duration) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

/// One HTTP response, with its whole (size-limited) body.
public struct PluginHTTPResponse: Sendable {
    /// The status code.
    public var status: Int
    /// Header fields, names lowercased.
    public var headers: [String: String]
    /// The body.
    public var body: Data

    /// Creates a response. Header names are lowercased.
    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
        self.body = body
    }
}

/// Sends one HTTP exchange. It must **not** follow redirects (``PluginFetcher`` does, checking every
/// hop against the allow-list), must not use shared cookies, credentials or caches, and must stop
/// reading once the body exceeds `maxResponseBytes`. Tests use a fake; the app uses
/// ``URLSessionPluginTransport``.
public protocol PluginHTTPTransport: Sendable {
    /// Sends `request` and returns the response as it came, redirects included.
    /// - Throws: ``PluginNetworkError`` (``PluginNetworkError/responseTooLarge(_:)`` past the limit).
    func send(_ request: PluginHTTPRequest, maxResponseBytes: Int) async throws -> PluginHTTPResponse
}

/// A transport that refuses every request: what plugins get when the app gives them no network.
public struct NoNetworkTransport: PluginHTTPTransport {
    /// Creates the transport.
    public init() {}

    public func send(_: PluginHTTPRequest, maxResponseBytes _: Int) async throws -> PluginHTTPResponse {
        throw PluginNetworkError.unavailable
    }
}

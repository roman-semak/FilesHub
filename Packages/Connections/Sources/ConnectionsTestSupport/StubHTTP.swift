import Foundation
import os

/// One answer of a ``StubHTTP`` handler.
public struct StubResponse: Sendable {
    /// HTTP status.
    public var status: Int
    /// Body bytes.
    public var body: Data
    /// Extra headers.
    public var headers: [String: String]

    /// Creates a response with a text body.
    public init(status: Int, body: String = "", headers: [String: String] = [:]) {
        self.init(status: status, data: Data(body.utf8), headers: headers)
    }

    /// Creates a response with a binary body.
    public init(status: Int, data: Data, headers: [String: String] = [:]) {
        self.status = status
        body = data
        self.headers = headers
    }
}

/// A tiny fake HTTP server for tests: requests to one host are answered by a handler. Each
/// instance has its own host, so tests running in parallel don't see each other's requests.
public final class StubHTTP: Sendable {
    /// Answers one request (with its body, which URLSession may have turned into a stream).
    public typealias Handler = @Sendable (URLRequest, Data) -> StubResponse

    private static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())
    private let requests = OSAllocatedUnfairLock(initialState: [(URLRequest, Data)]())
    /// The host this stub answers, e.g. `stub-1a2b3c4d.test`.
    public let host = "stub-\(UUID().uuidString.prefix(8).lowercased()).test"
    /// A session whose requests to ``host`` reach the handler.
    public let session: URLSession

    /// Creates a stub answering with `handler`.
    public init(_ handler: @escaping Handler) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        let requests = requests
        Self.handlers.withLock {
            $0[host] = { request, body in
                requests.withLock { $0.append((request, body)) }
                return handler(request, body)
            }
        }
    }

    /// `https://<host><path>`.
    public func url(_ path: String) -> URL {
        URL(string: "https://\(host)\(path)") ?? URL(filePath: "/")
    }

    /// Requests received, with their bodies.
    public var received: [(request: URLRequest, body: String)] {
        requests.withLock { $0.map { ($0.0, String(bytes: $0.1, encoding: .utf8) ?? "") } }
    }

    static func handler(for host: String?) -> Handler? {
        host.flatMap { host in handlers.withLock { $0[host] } }
    }
}

/// Answers requests from ``StubHTTP`` handlers.
public final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    override public static func canInit(with request: URLRequest) -> Bool {
        StubHTTP.handler(for: request.url?.host()) != nil
    }

    override public static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override public func startLoading() {
        guard let url = request.url, let handler = StubHTTP.handler(for: url.host()) else { return }
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let answer = handler(request, body)
        let headers = ["Content-Type": "application/json"].merging(answer.headers) { $1 }
        let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers
        )
        if let response {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override public func stopLoading() {}

    /// URLSession hands bodies of POSTs to a URLProtocol as a stream.
    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

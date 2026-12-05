import Foundation
import os

/// A tiny fake HTTP server: requests to one host are answered by a handler. Each test uses its
/// own host, so tests running in parallel don't see each other's requests.
final class StubHTTP: Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> (status: Int, body: String)

    private static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())
    private let requests = OSAllocatedUnfairLock(initialState: [(URLRequest, Data)]())
    let host = "stub-\(UUID().uuidString.prefix(8).lowercased()).test"
    let session: URLSession

    init(_ handler: @escaping Handler) {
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

    func url(_ path: String) -> URL {
        URL(string: "https://\(host)\(path)") ?? URL(filePath: "/")
    }

    /// Requests received, with their bodies.
    var received: [(request: URLRequest, body: String)] {
        requests.withLock { $0.map { ($0.0, String(bytes: $0.1, encoding: .utf8) ?? "") } }
    }

    static func handler(for host: String?) -> Handler? {
        host.flatMap { host in handlers.withLock { $0[host] } }
    }
}

/// Answers requests from ``StubHTTP`` handlers.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool {
        StubHTTP.handler(for: request.url?.host()) != nil
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let handler = StubHTTP.handler(for: url.host()) else { return }
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let (status, text) = handler(request, body)
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]
        )
        if let response {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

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

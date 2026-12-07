import Foundation
import os

/// A tiny fake GitHub API for update tests. Each instance owns a unique host, so tests running in
/// parallel never see each other's requests. (Features can't depend on the Connections test helpers.)
final class StubGitHub: Sendable {
    /// What the stub answers: a status and a JSON body, or a transport failure.
    enum Reply: Sendable {
        case response(status: Int, body: String)
        case failure(URLError.Code)
    }

    private struct Entry {
        var reply: Reply
        var requests: [URLRequest] = []
    }

    private static let entries = OSAllocatedUnfairLock(initialState: [String: Entry]())
    let host = "stub-\(UUID().uuidString.prefix(8).lowercased()).test"
    let session: URLSession

    init(_ reply: Reply) {
        let configuration = URLSessionConfiguration.ephemeral
        // URLSession asks each protocol class whether it handles a request; ours claims our stub hosts.
        configuration.protocolClasses = [StubGitHubProtocol.self]
        session = URLSession(configuration: configuration)
        let host = host
        Self.entries.withLock { $0[host] = Entry(reply: reply) }
    }

    var apiBase: URL {
        URL(string: "https://\(host)") ?? URL(filePath: "/")
    }

    var requests: [URLRequest] {
        let host = host
        return Self.entries.withLock { $0[host]?.requests ?? [] }
    }

    /// Records the request and returns the reply, or nil when `host` isn't a stub host.
    static func answer(_ request: URLRequest) -> Reply? {
        guard let host = request.url?.host() else { return nil }
        return entries.withLock {
            $0[host]?.requests.append(request)
            return $0[host]?.reply
        }
    }

    static func handles(_ request: URLRequest) -> Bool {
        guard let host = request.url?.host() else { return false }
        return entries.withLock { $0[host] != nil }
    }
}

/// Answers requests of a `StubGitHub` session.
final class StubGitHubProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool {
        StubGitHub.handles(request)
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let reply = StubGitHub.answer(request) else { return }
        switch reply {
        case let .response(status, body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            if let response {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }

    override func stopLoading() {}
}

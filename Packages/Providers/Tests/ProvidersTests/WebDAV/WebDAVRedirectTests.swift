import Connections
import Foundation
import Testing
@testable import Providers

struct WebDAVRedirectTests {
    private func delegate() -> WebDAVSessionDelegate {
        WebDAVSessionDelegate(
            credentials: WebDAVCredentials(user: "u", password: "p"),
            certificates: TrustedCertificateStore(fileURL: URL(fileURLWithPath: "/dev/null")),
            acceptedPins: []
        )
    }

    private func task(_ method: String, _ url: String) throws -> URLSessionTask {
        var request = try URLRequest(url: #require(URL(string: url)))
        request.httpMethod = method
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.httpBody = Data("<propfind/>".utf8)
        // Never resumed: only its originalRequest is used.
        return URLSession.shared.dataTask(with: request)
    }

    private func response(_ url: String) throws -> HTTPURLResponse {
        let target = try #require(URL(string: url))
        return try #require(HTTPURLResponse(url: target, statusCode: 301, httpVersion: nil, headerFields: nil))
    }

    @Test func sameHostKeepsMethodHeadersAndBody() async throws {
        let task = try task("PROPFIND", "https://dav.example.com/folder")
        let target = try URLRequest(url: #require(URL(string: "https://dav.example.com/folder/")))
        let moved = try response("https://dav.example.com/folder")
        let redirected = await delegate().urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: moved,
            newRequest: target
        )
        #expect(redirected?.url?.absoluteString == "https://dav.example.com/folder/")
        #expect(redirected?.httpMethod == "PROPFIND")
        #expect(redirected?.value(forHTTPHeaderField: "Depth") == "1")
        #expect(redirected?.httpBody == Data("<propfind/>".utf8))
    }

    @Test func otherHostIsNotFollowed() async throws {
        let task = try task("PUT", "https://dav.example.com/a.txt")
        let target = try URLRequest(url: #require(URL(string: "https://evil.example.net/a.txt")))
        let moved = try response("https://dav.example.com/a.txt")
        let redirected = await delegate().urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: moved,
            newRequest: target
        )
        #expect(redirected == nil)
    }
}

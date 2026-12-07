import Core
import Foundation
import VFS
import VFSTestSupport
@testable import Mount

/// An in-memory connection: hands out scripted input pieces, then reports end of stream, and
/// records everything sent.
actor MemoryChannel: ByteChannel {
    private var input: [Data]
    private(set) var output = Data()

    init(_ pieces: [Data]) {
        input = pieces
    }

    func receive() -> Data? {
        input.isEmpty ? nil : input.removeFirst()
    }

    func send(_ data: Data) {
        output.append(data)
    }
}

/// A parsed response read back from raw output.
struct RawResponse {
    let status: Int
    let headers: HTTPHeaders
    let body: Data

    var text: String {
        String(bytes: body, encoding: .utf8) ?? ""
    }
}

enum TestHTTP {
    static let credentials = MountCredentials(user: "tester", password: "s3cret")
    static let volume = "Vol"

    /// `Authorization: Basic …` for ``credentials``.
    static var basic: String {
        "Basic " + Data("\(credentials.user):\(credentials.password)".utf8).base64EncodedString()
    }

    /// A request in wire format, with Host and Basic auth unless given.
    static func request(
        _ method: String, _ target: String, headers: [(String, String)] = [], body: Data? = nil,
        auth: Bool = true, host: String = "127.0.0.1:8080"
    ) -> Data {
        var text = "\(method) \(target) HTTP/1.1\r\nHost: \(host)\r\n"
        if auth {
            text += "Authorization: \(basic)\r\n"
        }
        for (name, value) in headers {
            text += "\(name): \(value)\r\n"
        }
        if let body, !headers.contains(where: { $0.0 == "Transfer-Encoding" }) {
            text += "Content-Length: \(body.count)\r\n"
        }
        var data = Data((text + "\r\n").utf8)
        data.append(body ?? Data())
        return data
    }

    /// Runs one session over `pieces` against `provider` (root `/`, volume ``volume``) and returns
    /// the parsed responses.
    static func exchange(
        _ pieces: [Data],
        provider: any FileSystemProvider,
        root: VFSPath = .root
    ) async -> [RawResponse] {
        let handler = DAVHandler(provider: provider, root: root, volumeName: volume)
        return await exchange(pieces, handler: handler)
    }

    static func exchange(_ pieces: [Data], handler: DAVHandler) async -> [RawResponse] {
        let channel = MemoryChannel(pieces)
        let session = HTTPSession(
            channel: channel, handler: handler, authenticator: RequestAuthenticator(credentials: credentials),
            allowedHosts: ["127.0.0.1:8080"]
        )
        await session.run()
        return await parse(channel.output)
    }

    /// Sends one request and returns its response.
    static func send(
        _ method: String, _ target: String, headers: [(String, String)] = [], body: Data? = nil,
        to provider: any FileSystemProvider
    ) async -> RawResponse {
        let responses = await exchange([request(method, target, headers: headers, body: body)], provider: provider)
        return responses.first ?? RawResponse(status: 0, headers: HTTPHeaders(), body: Data())
    }

    /// Splits raw output into responses (Content-Length and chunked bodies; 1xx skipped).
    static func parse(_ output: Data) -> [RawResponse] {
        var rest = output
        var responses: [RawResponse] = []
        let separator = Data("\r\n\r\n".utf8)
        while let end = rest.firstRange(of: separator) {
            let headText = String(bytes: rest[rest.startIndex ..< end.lowerBound], encoding: .utf8) ?? ""
            rest = Data(rest[end.upperBound...])
            var lines = headText.components(separatedBy: "\r\n")
            let status = Int(lines.removeFirst().split(separator: " ")[1]) ?? 0
            var headers = HTTPHeaders()
            for line in lines {
                let parts = line.split(separator: ":", maxSplits: 1)
                headers.add(String(parts[0]), parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
            }
            if status == 100 {
                continue
            }
            var body = Data()
            if headers["Transfer-Encoding"] == "chunked" {
                (body, rest) = dechunk(rest)
            } else if let length = Int(headers["Content-Length"] ?? "0"), length <= rest.count {
                body = Data(rest.prefix(length))
                rest = Data(rest.dropFirst(length))
            }
            responses.append(RawResponse(status: status, headers: headers, body: body))
        }
        return responses
    }

    private static func dechunk(_ data: Data) -> (Data, Data) {
        var rest = data
        var body = Data()
        let crlf = Data("\r\n".utf8)
        while let lineEnd = rest.firstRange(of: crlf) {
            let line = String(bytes: rest[rest.startIndex ..< lineEnd.lowerBound], encoding: .utf8) ?? "0"
            let size = Int(line, radix: 16) ?? 0
            rest = Data(rest[lineEnd.upperBound...])
            if size == 0 {
                rest = Data(rest.dropFirst(2))
                break
            }
            body.append(rest.prefix(size))
            rest = Data(rest.dropFirst(size + 2))
        }
        return (body, rest)
    }

    /// An in-memory provider with `/docs/a b.txt` ("hello world") and `/docs/sub/`.
    static func sampleProvider() async throws -> InMemoryProvider {
        let provider = InMemoryProvider(batchSize: 2, chunkSize: 4)
        try await provider.makeDirectory(VFSPath("/docs"))
        try await provider.makeDirectory(VFSPath("/docs/sub"))
        try await provider.writeAll(VFSPath("/docs/a b.txt"), data: Data("hello world".utf8))
        return provider
    }
}

import Foundation

/// How a request body is delimited (RFC 9112 §6).
enum BodyFraming: Equatable, Sendable {
    /// No body.
    case none
    /// `Content-Length: n`.
    case length(Int64)
    /// `Transfer-Encoding: chunked`.
    case chunked
}

/// The request line and headers of one HTTP/1.x request.
struct HTTPRequestHead: Sendable, Equatable {
    /// `GET`, `PROPFIND`… (case-sensitive, as HTTP defines it).
    let method: String
    /// The request target as sent: an origin-form path (`/Vol/a%20b`), an absolute URL or `*`.
    let target: String
    /// 0 for HTTP/1.0, 1 for HTTP/1.1.
    let minorVersion: Int
    /// The header fields.
    let headers: HTTPHeaders

    /// How the body is delimited. Validated by ``parse(_:)``, so it can't fail here.
    let framing: BodyFraming

    /// Whether the client wants the connection kept open after the response.
    var keepAlive: Bool {
        let connection = headers["Connection"]?.lowercased() ?? ""
        return minorVersion == 1 ? !connection.contains("close") : connection.contains("keep-alive")
    }

    /// Whether the client waits for `100 Continue` before it sends the body.
    var expectsContinue: Bool {
        headers["Expect"]?.lowercased() == "100-continue" && framing != .none
    }

    /// Parses the bytes before the blank line (without the final CRLF CRLF).
    static func parse(_ bytes: Data) throws(HTTPParseError) -> HTTPRequestHead {
        guard bytes.count <= HTTPLimits.maxHeadBytes else { throw .headTooLarge }
        // Header bytes are ASCII in practice; Latin-1 decodes any byte, so nothing is lost or rejected here.
        guard let text = String(bytes: bytes, encoding: .isoLatin1) else { throw .malformed("encoding") }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw .malformed("request line") }
        let (method, target) = try parseMethodAndTarget(parts[0], parts[1])
        let minor = try parseVersion(parts[2])
        guard lines.count <= HTTPLimits.maxHeaderCount else { throw .tooManyHeaders }
        var headers = HTTPHeaders()
        for line in lines {
            let (name, value) = try parseField(line)
            headers.add(name, value)
        }
        let framing = try framing(of: headers)
        return HTTPRequestHead(method: method, target: target, minorVersion: minor, headers: headers, framing: framing)
    }

    private static func parseMethodAndTarget(
        _ method: Substring, _ target: Substring
    ) throws(HTTPParseError) -> (String, String) {
        guard isToken(method), !target.isEmpty else { throw .malformed("request line") }
        guard target.allSatisfy({ $0.isASCII && !$0.isWhitespace && $0 != "\0" }) else {
            throw .malformed("request target")
        }
        return (String(method), String(target))
    }

    /// The minor version: 1 for HTTP/1.1, 0 for HTTP/1.0.
    private static func parseVersion(_ version: Substring) throws(HTTPParseError) -> Int {
        switch version {
        case "HTTP/1.1": 1
        case "HTTP/1.0": 0
        default:
            guard version.hasPrefix("HTTP/") else { throw .malformed("version") }
            throw .unsupportedVersion
        }
    }

    private static func parseField(_ line: String) throws(HTTPParseError) -> (String, String) {
        // Folded lines (obs-fold) and spaces before the colon are refused (RFC 9112 §5.1–5.2):
        // proxies disagree on them, which is how request smuggling starts.
        guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else {
            throw .malformed("header line")
        }
        let name = line[..<colon]
        guard isToken(name) else { throw .malformed("header name") }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: [" ", "\t"])
        guard !value.contains("\0"), !value.contains("\r"), !value.contains("\n") else {
            throw .malformed("header value")
        }
        return (String(name), value)
    }

    private static func framing(of headers: HTTPHeaders) throws(HTTPParseError) -> BodyFraming {
        let encodings = headers.values("Transfer-Encoding")
        let lengths = headers.values("Content-Length")
        if !encodings.isEmpty {
            // Both headers at once is ambiguous: refuse instead of guessing (RFC 9112 §6.3).
            guard lengths.isEmpty else { throw .malformed("Content-Length with Transfer-Encoding") }
            guard encodings.count == 1, encodings[0].lowercased() == "chunked" else {
                throw .unsupportedTransferEncoding
            }
            return .chunked
        }
        guard let first = lengths.first else { return .none }
        guard lengths.allSatisfy({ $0 == first }), first.count <= 18, !first.isEmpty,
              first.allSatisfy(\.isASCIIDigit), let length = Int64(first)
        else { throw .malformed("Content-Length") }
        return length == 0 ? .none : .length(length)
    }

    /// RFC 9110 `token`: the characters allowed in methods and header names.
    private static func isToken(_ text: Substring) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            scalar
                .isASCII &&
                (CharacterSet.alphanumerics.contains(scalar) || "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar))
        }
    }
}

extension Character {
    /// `0`–`9` only (`isNumber` also accepts other scripts' digits).
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}

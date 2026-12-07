import CryptoKit
import Foundation

/// Checks a request's `Authorization` header against the mount's credentials.
///
/// Both Digest (RFC 7616, MD5, `qop=auth`) and Basic are offered. The system WebDAV client picks
/// Digest, the stronger one it supports; without it, it would send Basic over plain HTTP and log a
/// warning that credentials went "insecurely" (see `man mount_webdav`, `-s`). Basic stays for
/// simple clients (tests, `curl`). Traffic never leaves 127.0.0.1 either way.
struct RequestAuthenticator: Sendable {
    let credentials: MountCredentials
    let realm = "DualPane"
    /// One server nonce for the server's lifetime. The password is random per mount and the
    /// socket is loopback-only, so replay protection with rotating nonces would add nothing.
    let nonce: String
    let opaque: String

    init(credentials: MountCredentials) {
        self.credentials = credentials
        var generator = SystemRandomNumberGenerator()
        nonce = (0 ..< 16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }.hexString
        opaque = (0 ..< 8).map { _ in UInt8.random(in: .min ... .max, using: &generator) }.hexString
    }

    /// The `WWW-Authenticate` values of a 401 response, Digest first.
    var challenges: [String] {
        [
            "Digest realm=\"\(realm)\", qop=\"auth\", algorithm=MD5, nonce=\"\(nonce)\", opaque=\"\(opaque)\"",
            "Basic realm=\"\(realm)\", charset=\"UTF-8\"",
        ]
    }

    /// Whether `authorization` (the header value) proves the credentials for this request.
    func isAuthorized(method: String, authorization: String?) -> Bool {
        guard let authorization else { return false }
        let (scheme, rest) = Self.splitScheme(authorization)
        switch scheme.lowercased() {
        case "basic": return checkBasic(rest)
        case "digest": return checkDigest(rest, method: method)
        default: return false
        }
    }

    private func checkBasic(_ token: Substring) -> Bool {
        guard let data = Data(base64Encoded: String(token.trimmingCharacters(in: .whitespaces))),
              let text = String(bytes: data, encoding: .utf8)
        else { return false }
        return Self.constantTimeEqual(text, credentials.user + ":" + credentials.password)
    }

    private func checkDigest(_ parameters: Substring, method: String) -> Bool {
        let fields = Self.parseParameters(parameters)
        guard let username = fields["username"], let response = fields["response"],
              fields["realm"] == realm, Self.constantTimeEqual(fields["nonce"] ?? "", nonce),
              Self.constantTimeEqual(username, credentials.user)
        else { return false }
        let algorithm = fields["algorithm"]?.uppercased() ?? "MD5"
        guard algorithm == "MD5" else { return false }
        let expected = Self.digestResponse(credentials: credentials, realm: realm, method: method, fields: fields)
        return expected.map { Self.constantTimeEqual($0, response.lowercased()) } ?? false
    }

    /// The `response` value a client computes (RFC 2617 §3.2.2.1) from the `Authorization`
    /// fields `uri`, `nonce`, `qop`, `nc` and `cnonce`. `nil` if fields are missing or `qop` is unsupported.
    static func digestResponse(
        credentials: MountCredentials, realm: String, method: String, fields: [String: String]
    ) -> String? {
        guard let uri = fields["uri"], let nonce = fields["nonce"] else { return nil }
        let nonceCount = fields["nc"]
        let clientNonce = fields["cnonce"]
        let ha1 = md5("\(credentials.user):\(realm):\(credentials.password)")
        let ha2 = md5("\(method):\(uri)")
        switch fields["qop"] {
        case nil:
            return md5("\(ha1):\(nonce):\(ha2)")
        case "auth":
            guard let nonceCount, let clientNonce else { return nil }
            return md5("\(ha1):\(nonce):\(nonceCount):\(clientNonce):auth:\(ha2)")
        default:
            return nil
        }
    }

    /// MD5 is what HTTP Digest defines and what the system client speaks; it is not used as a
    /// security boundary here (CryptoKit calls it `Insecure.MD5` for that reason).
    private static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).hexString
    }

    private static func splitScheme(_ header: String) -> (Substring, Substring) {
        let trimmed = header.drop { $0 == " " }
        guard let space = trimmed.firstIndex(of: " ") else { return (trimmed, "") }
        return (trimmed[..<space], trimmed[trimmed.index(after: space)...])
    }

    /// Parses `a="x", b=y` (quoted strings may contain `\"` and commas).
    static func parseParameters(_ text: Substring) -> [String: String] {
        var result: [String: String] = [:]
        var scanner = Substring(text)
        while true {
            scanner = scanner.drop { $0 == " " || $0 == "," }
            guard let equals = scanner.firstIndex(of: "=") else { break }
            let key = scanner[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            scanner = scanner[scanner.index(after: equals)...]
            let (value, rest) = readValue(scanner)
            result[key] = value
            scanner = rest
        }
        return result
    }

    private static func readValue(_ text: Substring) -> (String, Substring) {
        guard text.first == "\"" else {
            let end = text.firstIndex(of: ",") ?? text.endIndex
            return (text[..<end].trimmingCharacters(in: .whitespaces), text[end...])
        }
        var value = ""
        var index = text.index(after: text.startIndex)
        var escaped = false
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if escaped {
                value.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                break
            } else {
                value.append(character)
            }
        }
        return (value, text[index...])
    }

    /// Compares without returning early, so timing doesn't reveal how much of a secret matched.
    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = UInt8(left.count == right.count ? 0 : 1)
        for index in 0 ..< max(left.count, right.count) {
            let lhsByte = index < left.count ? left[index] : 0
            let rhsByte = index < right.count ? right[index] : 0
            difference |= lhsByte ^ rhsByte
        }
        return difference == 0
    }
}

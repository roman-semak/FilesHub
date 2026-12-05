import CryptoKit
import Foundation

/// Result of checking a server's key against `known_hosts` files.
public enum HostKeyStatus: Sendable, Hashable {
    /// A saved key matches.
    case trusted
    /// No key saved for this host.
    case unknown
    /// Keys are saved for this host but none matches: possibly an attack. Holds one saved fingerprint.
    case changed(previousFingerprint: String)
    /// The key is marked `@revoked`.
    case revoked
}

/// Entries of one OpenSSH `known_hosts` file: plain and hashed (`|1|salt|hash`) host names,
/// `[host]:port`, wildcards, negation and `@revoked`. `@cert-authority` lines are ignored.
public struct KnownHosts: Sendable {
    enum Hosts: Sendable {
        case patterns([String])
        case hashed(salt: Data, hash: Data)
    }

    struct Entry: Sendable {
        var hosts: Hosts
        var key: HostKey
        var revoked: Bool
    }

    var entries: [Entry]

    /// Parses file contents. Malformed lines are skipped.
    public init(text: String) {
        entries = text.split(whereSeparator: \.isNewline).compactMap { Self.entry(String($0)) }
    }

    /// Reads a file; a missing or unreadable file gives no entries.
    public init(contentsOf url: URL) {
        self.init(text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }

    /// The name OpenSSH looks up: `host`, or `[host]:port` when the port isn't 22.
    public static func lookupName(host: String, port: Int) -> String {
        port == 22 ? host : "[\(host)]:\(port)"
    }

    /// Checks `key` for `host:port` against several files at once (a match in any of them wins).
    public static func status(of key: HostKey, host: String, port: Int, in files: [KnownHosts]) -> HostKeyStatus {
        let name = lookupName(host: host, port: port)
        let entries = files.flatMap(\.entries).filter { $0.matches(name) }
        if entries.contains(where: { $0.revoked && $0.key == key }) {
            return .revoked
        }
        let valid = entries.filter { !$0.revoked }
        if valid.contains(where: { $0.key == key }) {
            return .trusted
        }
        // Prefer reporting a saved key of the same type: that's the one that "changed".
        if let previous = valid.first(where: { $0.key.algorithm == key.algorithm }) ?? valid.first {
            return .changed(previousFingerprint: previous.key.fingerprint)
        }
        return .unknown
    }

    private static func entry(_ line: String) -> Entry? {
        var fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = fields.first, !first.hasPrefix("#") else { return nil }
        var revoked = false
        if first.hasPrefix("@") {
            guard first == "@revoked" else { return nil }
            revoked = true
            fields.removeFirst()
        }
        guard fields.count >= 3, let key = HostKey(openSSH: "\(fields[1]) \(fields[2])") else { return nil }
        return Entry(hosts: hosts(fields[0]), key: key, revoked: revoked)
    }

    private static func hosts(_ field: String) -> Hosts {
        let parts = field.split(separator: "|", omittingEmptySubsequences: false)
        if field.hasPrefix("|1|"), parts.count == 4,
           let salt = Data(base64Encoded: String(parts[2])), let hash = Data(base64Encoded: String(parts[3]))
        {
            return .hashed(salt: salt, hash: hash)
        }
        return .patterns(field.split(separator: ",").map(String.init))
    }
}

extension KnownHosts.Entry {
    func matches(_ name: String) -> Bool {
        switch hosts {
        case let .patterns(patterns):
            return HostPattern.matches(name, list: patterns)
        case let .hashed(salt, hash):
            // Hashed entries store HMAC-SHA1(key: salt, message: name); compare to recompute.
            let code = HMAC<Insecure.SHA1>.authenticationCode(for: Data(name.utf8), using: SymmetricKey(data: salt))
            return Data(code) == hash
        }
    }
}

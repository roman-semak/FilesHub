import Foundation

/// One entry of a plugin's network allow-list: an exact host name (or IPv4 address) and port,
/// e.g. `api.example.com` (port 443) or `files.example.com:8443` (ADR 0019).
///
/// There are no wildcards and no IPv6 literals. `localhost` or an IP address is allowed only when
/// the manifest names it literally, and still only over HTTPS.
public struct PluginHost: Hashable, Sendable, Comparable, CustomStringConvertible {
    /// The HTTPS port used when an entry or URL doesn't name one.
    public static let defaultPort = 443
    /// Longest host name accepted (the DNS limit).
    static let maxNameLength = 253

    /// The host name, lowercased.
    public let name: String
    /// The port.
    public let port: Int

    /// Creates an entry from already checked parts.
    init(validatedName name: String, port: Int) {
        self.name = name
        self.port = port
    }

    /// Parses `host` or `host:port` as written in `manifest.json`. `nil` when it isn't a plain
    /// host name or IPv4 address with an optional port.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1 ... 2).contains(parts.count) else { return nil }
        var port = Self.defaultPort
        if parts.count == 2 {
            guard let value = Int(parts[1]), (1 ... 65535).contains(value), String(value) == parts[1] else {
                return nil
            }
            port = value
        }
        guard let name = Self.normalizedName(String(parts[0])) else { return nil }
        self.init(validatedName: name, port: port)
    }

    /// `name` lowercased if it is a valid DNS name or IPv4 address, else `nil`. Labels are
    /// `a-z`, `0-9` and `-` (not first or last), 1–63 characters; no empty labels, so no
    /// trailing dot, which would name the same server under a different spelling.
    static func normalizedName(_ name: String) -> String? {
        let lowered = name.lowercased()
        guard (1 ... maxNameLength).contains(lowered.utf8.count) else { return nil }
        let labels = lowered.split(separator: ".", omittingEmptySubsequences: false)
        let valid = labels.allSatisfy { label in
            guard (1 ... 63).contains(label.utf8.count), label.first != "-", label.last != "-" else { return false }
            return label.unicodeScalars.allSatisfy { scalar in
                switch scalar {
                case "a" ... "z", "0" ... "9", "-": true
                default: false
                }
            }
        }
        return valid ? lowered : nil
    }

    public var description: String {
        port == Self.defaultPort ? name : "\(name):\(port)"
    }

    public static func < (lhs: PluginHost, rhs: PluginHost) -> Bool {
        (lhs.name, lhs.port) < (rhs.name, rhs.port)
    }
}

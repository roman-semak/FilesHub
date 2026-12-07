import Foundation

/// The user name and password of one mount. Made up per mount, kept only in memory (the server
/// and the mounter hold them until unmount), never written to disk, the Keychain or a log.
public struct MountCredentials: Sendable, Equatable {
    /// The user name, e.g. `dualpane-3f9a1c0e`.
    public let user: String
    /// 32 random bytes, base64url-encoded.
    public let password: String

    /// Creates credentials (tests use fixed ones).
    public init(user: String, password: String) {
        self.user = user
        self.password = password
    }

    /// Fresh random credentials. `SystemRandomNumberGenerator` is a CSPRNG on Apple platforms
    /// (it reads `arc4random_buf`), so it is fine for secrets.
    public static func random() -> MountCredentials {
        var generator = SystemRandomNumberGenerator()
        let userBytes = (0 ..< 4).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        let passwordBytes = (0 ..< 32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        let password = Data(passwordBytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return MountCredentials(user: "dualpane-" + userBytes.hexString, password: password)
    }
}

/// Redacted, so printing credentials (e.g. in a test failure or `dump`) never shows the password.
extension MountCredentials: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        "MountCredentials(user: \(user), password: <redacted>)"
    }

    public var debugDescription: String {
        description
    }
}

extension Sequence<UInt8> {
    /// Lowercase hex, two digits per byte.
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

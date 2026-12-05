import CryptoKit
import Foundation
import Security

/// Proof Key for Code Exchange (RFC 7636): lets a desktop app use OAuth without a client secret.
/// The app sends a hash of a random verifier when asking for a code, and the verifier itself when
/// exchanging the code, so a stolen code is useless to anyone else.
public struct PKCE: Sendable, Hashable {
    /// The random secret, kept in memory for one sign-in only.
    public let verifier: String
    /// `BASE64URL(SHA256(verifier))`, sent with the authorization request.
    public let challenge: String
    /// Always `S256`.
    public let method = "S256"

    /// A fresh verifier from 32 random bytes (43 characters).
    public init() {
        self.init(verifier: Self.randomToken(bytes: 32))
    }

    /// A known verifier, for tests (RFC 7636 appendix B).
    public init(verifier: String) {
        self.verifier = verifier
        challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Base64url without padding (RFC 4648 §5).
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Random URL-safe text from the system's secure generator.
    static func randomToken(bytes count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "the system random generator failed")
        return base64URL(Data(bytes))
    }
}

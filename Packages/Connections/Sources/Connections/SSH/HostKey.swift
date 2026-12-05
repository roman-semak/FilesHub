import CryptoKit
import Foundation

/// A server's SSH public key as it appears on the wire and in `known_hosts`.
public struct HostKey: Sendable, Hashable {
    /// Algorithm, e.g. `ssh-ed25519`, `ecdsa-sha2-nistp256`, `ssh-rsa`.
    public let algorithm: String
    /// The key blob (base64-decoded third field of a `known_hosts` line).
    public let data: Data

    /// Creates a key.
    public init(algorithm: String, data: Data) {
        self.algorithm = algorithm
        self.data = data
    }

    /// Parses `ssh-ed25519 AAAA… [comment]` (a `.pub` file or the key part of a known_hosts line).
    public init?(openSSH line: some StringProtocol) {
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, let data = Data(base64Encoded: String(parts[1])) else { return nil }
        self.init(algorithm: String(parts[0]), data: data)
    }

    /// `SHA256:…` fingerprint, the format `ssh-keygen -l` and OpenSSH prompts show.
    public var fingerprint: String {
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    /// `algorithm base64` as written to `known_hosts`.
    public var openSSHString: String {
        "\(algorithm) \(data.base64EncodedString())"
    }
}

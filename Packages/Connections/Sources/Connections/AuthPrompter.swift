import Foundation

/// What the user typed when asked for a password or passphrase.
public struct SecretAnswer: Sendable, Hashable {
    /// The secret. Never log it.
    public let secret: String
    /// Whether to save it in the Keychain.
    public let remember: Bool

    /// Creates an answer.
    public init(secret: String, remember: Bool) {
        self.secret = secret
        self.remember = remember
    }
}

/// A server identity (SSH host key or TLS certificate) that needs the user's decision.
public struct TrustRequest: Sendable, Hashable {
    /// Why the user is asked.
    public enum Reason: Sendable, Hashable {
        /// Never seen before.
        case unknown
        /// Differs from the saved one, which may mean an attack. Holds the saved fingerprint.
        case changed(previousFingerprint: String)
        /// A certificate the system doesn't trust (self-signed, expired, wrong name).
        case untrusted(details: String)
    }

    /// The profile being connected.
    public let profile: ConnectionProfile
    /// Key or certificate type, e.g. `ssh-ed25519`.
    public let algorithm: String
    /// `SHA256:…` fingerprint shown to the user.
    public let fingerprint: String
    /// Why the user is asked.
    public let reason: Reason

    /// Creates a request.
    public init(profile: ConnectionProfile, algorithm: String, fingerprint: String, reason: Reason) {
        self.profile = profile
        self.algorithm = algorithm
        self.fingerprint = fingerprint
        self.reason = reason
    }
}

/// The user's answer to a ``TrustRequest``.
public enum TrustDecision: Sendable, Hashable {
    /// Don't connect.
    case reject
    /// Connect this time only.
    case acceptOnce
    /// Connect and remember the key or certificate.
    case acceptAndSave
}

/// Asks the user things while connecting. Providers call it; the UI implements it with sheets.
/// Every method may wait as long as the user takes.
public protocol AuthPrompter: Sendable {
    /// Asks for the login password. `nil` means the user cancelled.
    /// `failedBefore` is true when the previous attempt was rejected by the server.
    func password(for profile: ConnectionProfile, failedBefore: Bool) async -> SecretAnswer?
    /// Asks for the passphrase of an encrypted private key. `nil` means the user cancelled.
    func passphrase(forKeyAt path: String, profile: ConnectionProfile, failedBefore: Bool) async -> SecretAnswer?
    /// Asks whether to trust an SSH host key or a TLS certificate.
    func trust(_ request: TrustRequest) async -> TrustDecision
}

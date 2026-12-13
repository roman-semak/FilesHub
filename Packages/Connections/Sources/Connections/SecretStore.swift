import Foundation

/// What a secret is for. One profile can have several, e.g. a password and a key passphrase.
public struct SecretKey: Sendable, Hashable {
    /// Kind of secret.
    public enum Kind: String, Sendable, CaseIterable {
        /// Login password.
        case password
        /// Passphrase of the profile's private key.
        case passphrase
        /// S3 secret access key (the key id is in the profile).
        case secretAccessKey = "secret-access-key"
        /// OAuth refresh token (Google Drive, Dropbox).
        case oauthToken = "oauth-token"
        /// Password of an encrypted archive the user chose to remember. Its `profileID` is a hash
        /// of the archive's identity (where it is, size, date), never of the password.
        case archivePassword = "archive-password"
        /// A secret a JavaScript plugin declared (ADR 0019). Its `profileID` is derived from the
        /// plugin id and the secret id, so each plugin has its own keys.
        case pluginSecret = "plugin-secret"
    }

    /// Profile the secret belongs to (for ``Kind/archivePassword``: the archive's identity hash;
    /// for ``Kind/pluginSecret``: a hash of the plugin and secret ids).
    public let profileID: UUID
    /// Kind of secret.
    public let kind: Kind

    /// Creates a key.
    public init(profileID: UUID, kind: Kind) {
        self.profileID = profileID
        self.kind = kind
    }

    /// Keychain account name: the profile id and kind, no host or user name.
    public var account: String {
        "\(profileID.uuidString)/\(kind.rawValue)"
    }
}

/// Where passwords and passphrases are kept. The real one is the Keychain (CLAUDE.md: secrets
/// never go to files, logs, UserDefaults or databases).
public protocol SecretStore: Sendable {
    /// The saved secret, or `nil` if there is none.
    func secret(for key: SecretKey) async throws -> String?
    /// Saves or replaces the secret.
    func setSecret(_ secret: String, for key: SecretKey) async throws
    /// Removes the secret. Removing a missing secret is not an error.
    func removeSecret(for key: SecretKey) async throws
}

public extension SecretStore {
    /// Removes every secret of a profile, e.g. when the profile is deleted.
    func removeSecrets(of profileID: UUID) async throws {
        for kind in SecretKey.Kind.allCases {
            try await removeSecret(for: SecretKey(profileID: profileID, kind: kind))
        }
    }
}

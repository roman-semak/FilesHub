/// How a connection logs in. Holds no secret: passwords, passphrases, secret access keys and
/// OAuth tokens live in a ``SecretStore``.
public enum AuthMethod: Sendable, Codable, Hashable {
    /// A password, asked for or read from the Keychain.
    case password
    /// A private key file (SFTP only). An encrypted key needs a passphrase.
    case privateKey(path: String)
    /// Use whatever `~/.ssh/config` says for this host (SFTP only).
    case sshConfig
    /// An S3 access key. The key id is the profile's `user` (AWS treats it as an identifier,
    /// not a secret); the secret access key is in the Keychain.
    case accessKey
    /// Signed in through the browser (Google Drive, Dropbox). The refresh token is in the Keychain;
    /// the profile's `user` holds the account name, for display only.
    case oauth

    /// The method without its details, e.g. for a picker or for ``ConnectionKind/supportedAuth``.
    public enum Kind: Sendable, Hashable, CaseIterable {
        case password, privateKey, sshConfig, accessKey, oauth
    }

    /// This method's kind.
    public var kind: Kind {
        switch self {
        case .password: .password
        case .privateKey: .privateKey
        case .sshConfig: .sshConfig
        case .accessKey: .accessKey
        case .oauth: .oauth
        }
    }
}

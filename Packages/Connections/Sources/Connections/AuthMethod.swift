/// How a connection logs in. Holds no secret: passwords and passphrases live in a ``SecretStore``.
public enum AuthMethod: Sendable, Codable, Hashable {
    /// A password, asked for or read from the Keychain.
    case password
    /// A private key file (SFTP only). An encrypted key needs a passphrase.
    case privateKey(path: String)
    /// Use whatever `~/.ssh/config` says for this host (SFTP only).
    case sshConfig
}

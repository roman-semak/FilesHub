import Connections

/// Everything an FTP connection needs besides the profile. Shared by all FTP providers of the app.
public struct FTPConnectionContext: Sendable {
    /// Saved passwords.
    public var secrets: any SecretStore
    /// Asks the user for passwords and certificate decisions.
    public var prompter: any AuthPrompter
    /// Certificates the user chose to trust.
    public var certificates: TrustedCertificateStore
    /// Seconds to wait for the TCP connection.
    public var connectTimeout: Int
    /// Parallel connections per server.
    public var maxConnections: Int

    /// Creates a context.
    public init(
        secrets: any SecretStore,
        prompter: any AuthPrompter,
        certificates: TrustedCertificateStore,
        connectTimeout: Int = 20,
        maxConnections: Int = 4
    ) {
        self.secrets = secrets
        self.prompter = prompter
        self.certificates = certificates
        self.connectTimeout = connectTimeout
        self.maxConnections = maxConnections
    }
}

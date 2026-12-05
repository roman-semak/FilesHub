import Connections
import Foundation

/// Everything a WebDAV provider needs besides the profile.
public struct WebDAVConnectionContext: Sendable {
    /// Saved passwords.
    public var secrets: any SecretStore
    /// Asks for passwords and certificate decisions.
    public var prompter: any AuthPrompter
    /// Certificates the user chose to trust (shared with FTPS).
    public var certificates: TrustedCertificateStore
    /// Seconds to wait for a response before giving up.
    public var timeout: TimeInterval
    /// Where uploads are spooled before they are sent (see ``WebDAVFileWriter``).
    public var spoolFolder: URL

    /// Creates a context.
    public init(
        secrets: any SecretStore,
        prompter: any AuthPrompter,
        certificates: TrustedCertificateStore,
        timeout: TimeInterval = 60,
        spoolFolder: URL = FileManager.default.temporaryDirectory.appending(path: "DualPane-WebDAV")
    ) {
        self.secrets = secrets
        self.prompter = prompter
        self.certificates = certificates
        self.timeout = timeout
        self.spoolFolder = spoolFolder
    }
}

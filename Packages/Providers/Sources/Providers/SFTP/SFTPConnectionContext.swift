import Connections
import Foundation

/// Everything an SFTP connection needs besides the profile. Shared by all SFTP providers of the app.
public struct SFTPConnectionContext: Sendable {
    /// Saved passwords and passphrases.
    public var secrets: any SecretStore
    /// Asks the user for passwords, passphrases and host key decisions.
    public var prompter: any AuthPrompter
    /// Accepted host keys (ours + `~/.ssh/known_hosts`).
    public var hostKeys: TrustedHostKeyStore
    /// The user's `~/.ssh/config`.
    public var sshConfig: SSHConfig
    /// Home folder and user name for `~`/`%` expansion and the default login name.
    public var environment: SSHConfig.Environment
    /// How long to wait for the TCP connection.
    public var connectTimeout: Duration

    /// Creates a context.
    public init(
        secrets: any SecretStore,
        prompter: any AuthPrompter,
        hostKeys: TrustedHostKeyStore,
        sshConfig: SSHConfig,
        environment: SSHConfig.Environment = .current,
        connectTimeout: Duration = .seconds(20)
    ) {
        self.secrets = secrets
        self.prompter = prompter
        self.hostKeys = hostKeys
        self.sshConfig = sshConfig
        self.environment = environment
        self.connectTimeout = connectTimeout
    }
}

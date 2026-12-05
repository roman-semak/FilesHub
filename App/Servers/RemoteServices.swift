import Connections
import Foundation
import os
import Providers
import UI

/// Builds the shared pieces for remote servers: saved profiles, Keychain, trusted keys and
/// certificates, the prompt center and the provider registry. One instance per app.
@MainActor
final class RemoteServices {
    let servers: ServersModel
    let prompts: AuthPromptCenter

    /// `nil` if Application Support can't be used; the app then runs without servers.
    init?() {
        // swift-log (Citadel, SwiftNIO) → os.Logger, warnings only. Must run once per process.
        RemoteLogging.bootstrap()
        do {
            let prompts = AuthPromptCenter()
            let secrets = KeychainSecretStore()
            let sftp = try SFTPConnectionContext(
                secrets: secrets,
                prompter: prompts,
                hostKeys: TrustedHostKeyStore.defaultStore(),
                sshConfig: SSHConfig.load()
            )
            let ftp = try FTPConnectionContext(
                secrets: secrets, prompter: prompts, certificates: TrustedCertificateStore.defaultStore()
            )
            let store = try ConnectionStore(fileURL: ConnectionStore.defaultFileURL())
            self.prompts = prompts
            servers = ServersModel(
                store: store, secrets: secrets, connector: ProviderRegistry(sftp: sftp, ftp: ftp)
            )
        } catch {
            Logger.app.error("Servers are unavailable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let servers = servers
        Task { await servers.load() }
    }
}

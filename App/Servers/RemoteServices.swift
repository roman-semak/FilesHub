import AppKit
import Connections
import Core
import Foundation
import os
import Providers
import UI
import VFS

/// Builds the shared pieces for remote servers: saved profiles, Keychain, trusted keys and
/// certificates, the prompt center and the provider registry. One instance per app.
@MainActor
final class RemoteServices {
    let servers: ServersModel
    let prompts: AuthPromptCenter
    let edits: RemoteEditsModel
    /// This build's OAuth client ids (Config/Secrets.xcconfig); cloud kinds without one are hidden.
    let cloud: CloudService.ClientIDs

    /// `nil` if Application Support can't be used; the app then runs without servers.
    /// - Parameter local: the local disk, where copies of edited remote files are kept.
    init?(local: any FileSystemProvider) {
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
            // FTPS and WebDAV share the user's trusted certificates.
            let certificates = try TrustedCertificateStore.defaultStore()
            let ftp = FTPConnectionContext(secrets: secrets, prompter: prompts, certificates: certificates)
            let webDAV = WebDAVConnectionContext(secrets: secrets, prompter: prompts, certificates: certificates)
            let s3 = S3ConnectionContext(secrets: secrets, prompter: prompts)
            let smb = SMBConnectionContext(secrets: secrets, prompter: prompts)
            // Cloud kinds need this build's OAuth client ids (Config/Secrets.xcconfig); without one
            // the service is unavailable.
            let cloud = CloudService.ClientIDs(infoDictionary: Bundle.main.infoDictionary)
            let browser = WebAuthenticationBrowser()
            let dropbox = cloud.configuration(for: .dropbox).map {
                DropboxConnectionContext(oauth: $0, secrets: secrets, browser: browser)
            }
            let googleDrive = cloud.configuration(for: .googleDrive).map {
                GoogleDriveConnectionContext(oauth: $0, secrets: secrets, browser: browser)
            }
            let store = try ConnectionStore(fileURL: ConnectionStore.defaultFileURL())
            edits = try RemoteEditsModel(local: local, cacheFolder: Self.editCacheFolder()) {
                NSWorkspace.shared.open($0)
            }
            edits.trashLeftovers()
            self.prompts = prompts
            self.cloud = cloud
            servers = ServersModel(
                store: store, secrets: secrets,
                connector: ProviderRegistry(
                    sftp: sftp, ftp: ftp, s3: s3, webDAV: webDAV, smb: smb, dropbox: dropbox,
                    googleDrive: googleDrive
                ),
                cloud: CloudSignIn(clientIDs: cloud, secrets: secrets, browser: browser)
            )
        } catch {
            Logger.app.error("Servers are unavailable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let servers = servers
        Task { await servers.load() }
    }

    /// `~/Library/Caches/app.dualpane/Edit`: copies of remote files being edited.
    private static func editCacheFolder() throws -> VFSPath {
        let caches = try FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        return try VFSPath(caches.appending(path: "app.dualpane/Edit").path)
    }
}

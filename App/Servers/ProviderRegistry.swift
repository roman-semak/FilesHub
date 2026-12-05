import Connections
import Core
import Providers
import UI
import VFS

/// Maps saved servers to live providers: one provider (and connection) per server, shared by
/// all panes and operations that use it. This is the only place that knows one protocol from another.
@MainActor
final class ProviderRegistry: ServerConnector {
    /// A live provider of either kind, with the two calls the registry needs beyond the VFS protocol.
    private enum Live {
        case sftp(SFTPProvider)
        case ftp(FTPProvider)
        case s3(S3Provider)
        case webDAV(WebDAVProvider)
        case smb(SMBProvider)
        case dropbox(DropboxProvider)
        case googleDrive(GoogleDriveProvider)

        var provider: any FileSystemProvider {
            switch self {
            case let .sftp(provider): provider
            case let .ftp(provider): provider
            case let .s3(provider): provider
            case let .webDAV(provider): provider
            case let .smb(provider): provider
            case let .dropbox(provider): provider
            case let .googleDrive(provider): provider
            }
        }

        func connect() async throws -> VFSPath {
            switch self {
            case let .sftp(provider): try await provider.connect()
            case let .ftp(provider): try await provider.connect()
            case let .s3(provider): try await provider.connect()
            case let .webDAV(provider): try await provider.connect()
            case let .smb(provider): try await provider.connect()
            case let .dropbox(provider): try await provider.connect()
            case let .googleDrive(provider): try await provider.connect()
            }
        }

        func disconnect() async {
            switch self {
            case let .sftp(provider): await provider.disconnect()
            case let .ftp(provider): await provider.disconnect()
            case let .s3(provider): await provider.disconnect()
            case let .webDAV(provider): await provider.disconnect()
            case let .smb(provider): await provider.disconnect()
            case let .dropbox(provider): await provider.disconnect()
            case let .googleDrive(provider): await provider.disconnect()
            }
        }
    }

    private let sftp: SFTPConnectionContext
    private let ftp: FTPConnectionContext
    private let s3: S3ConnectionContext
    private let webDAV: WebDAVConnectionContext
    private let smb: SMBConnectionContext
    /// `nil` when this build has no Dropbox app key.
    private let dropbox: DropboxConnectionContext?
    /// `nil` when this build has no Google OAuth client id.
    private let googleDrive: GoogleDriveConnectionContext?
    private var live: [ConnectionProfile.ID: Live] = [:]

    init(
        sftp: SFTPConnectionContext, ftp: FTPConnectionContext, s3: S3ConnectionContext,
        webDAV: WebDAVConnectionContext, smb: SMBConnectionContext, dropbox: DropboxConnectionContext?,
        googleDrive: GoogleDriveConnectionContext?
    ) {
        self.sftp = sftp
        self.ftp = ftp
        self.s3 = s3
        self.webDAV = webDAV
        self.smb = smb
        self.dropbox = dropbox
        self.googleDrive = googleDrive
    }

    func open(_ profile: ConnectionProfile) async throws -> (provider: any FileSystemProvider, startFolder: VFSPath) {
        let entry = try live[profile.id] ?? make(profile)
        live[profile.id] = entry
        do {
            return try await (entry.provider, entry.connect())
        } catch {
            // A failed first connection leaves nothing behind; the next attempt starts fresh.
            live[profile.id] = nil
            await entry.disconnect()
            throw error
        }
    }

    func close(_ profileID: ConnectionProfile.ID) async {
        guard let entry = live.removeValue(forKey: profileID) else { return }
        await entry.disconnect()
    }

    func test(_ profile: ConnectionProfile) async throws {
        let entry = try make(profile)
        defer { Task { await entry.disconnect() } }
        _ = try await entry.connect()
    }

    private func make(_ profile: ConnectionProfile) throws -> Live {
        switch profile.kind {
        case .sftp: .sftp(SFTPProvider(profile: profile, context: sftp))
        case .ftp, .ftps, .ftpsImplicit: .ftp(FTPProvider(profile: profile, context: ftp))
        case .s3: .s3(S3Provider(profile: profile, context: s3))
        case .webdav, .webdavs: .webDAV(WebDAVProvider(profile: profile, context: webDAV))
        case .smb: .smb(SMBProvider(profile: profile, context: smb))
        case .dropbox: try .dropbox(DropboxProvider(profile: profile, context: configured(dropbox)))
        case .googleDrive:
            try .googleDrive(GoogleDriveProvider(profile: profile, context: configured(googleDrive)))
        }
    }

    /// The context of a cloud service, if this build has its client id.
    private func configured<Context>(_ context: Context?) throws -> Context {
        guard let context else { throw OAuthError.notConfigured }
        return context
    }
}

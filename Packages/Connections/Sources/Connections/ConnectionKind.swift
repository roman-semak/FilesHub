/// The protocol a saved connection speaks.
public enum ConnectionKind: String, Sendable, Codable, CaseIterable, Hashable {
    /// SFTP over SSH.
    case sftp
    /// Plain FTP. Passwords travel unencrypted.
    case ftp
    /// FTP upgraded to TLS with `AUTH TLS` on the normal port (explicit FTPS).
    case ftps
    /// FTP inside TLS from the first byte, usually on port 990 (implicit FTPS).
    case ftpsImplicit = "ftps-implicit"
    /// Amazon S3 or an S3-compatible service (MinIO, Backblaze B2, Cloudflare R2), see ADR 0010.
    case s3
    /// WebDAV over plain HTTP. Passwords travel unencrypted (Basic) or hashed (Digest).
    case webdav
    /// WebDAV over HTTPS.
    case webdavs
    /// An SMB share, mounted by the system (ADR 0012).
    case smb
    /// Google Drive, signed in with OAuth (ADR 0013).
    case googleDrive = "gdrive"
    /// Dropbox, signed in with OAuth (ADR 0013).
    case dropbox

    /// The port used when the profile doesn't set one.
    public var defaultPort: Int {
        switch self {
        case .sftp: 22
        case .ftp, .ftps: 21
        case .ftpsImplicit: 990
        case .webdav: 80
        case .smb: 445
        case .s3, .webdavs, .googleDrive, .dropbox: 443
        }
    }

    /// URL scheme shown to the user, e.g. in the path bar.
    public var scheme: String {
        switch self {
        case .sftp: "sftp"
        case .ftp: "ftp"
        case .ftps, .ftpsImplicit: "ftps"
        case .s3: "s3"
        case .webdav: "http"
        case .webdavs: "https"
        case .smb: "smb"
        case .googleDrive: "gdrive"
        case .dropbox: "dropbox"
        }
    }

    /// Whether the user types a server name. Clouds have a fixed one, and S3 takes an endpoint URL
    /// (or none, for AWS) instead.
    public var needsHost: Bool {
        switch self {
        case .sftp, .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .smb: true
        case .s3, .googleDrive, .dropbox: false
        }
    }

    /// Whether the connection signs in through the browser (OAuth) instead of a password.
    public var isCloud: Bool {
        self == .googleDrive || self == .dropbox
    }

    /// The ways this protocol can log in. The first one is the default for a new profile.
    public var supportedAuth: [AuthMethod.Kind] {
        switch self {
        case .sftp: [.password, .privateKey, .sshConfig]
        case .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .smb: [.password]
        case .s3: [.accessKey]
        case .googleDrive, .dropbox: [.oauth]
        }
    }

    /// The login a new profile of this kind starts with.
    public var defaultAuth: AuthMethod {
        switch supportedAuth.first {
        case .accessKey: .accessKey
        case .oauth: .oauth
        case .sshConfig: .sshConfig
        case .password, .privateKey, nil: .password
        }
    }
}

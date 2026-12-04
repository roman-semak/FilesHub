/// The kinds of file system this app will support. Each concrete provider lands in its own
/// milestone (see docs/ROADMAP.md) and must pass `VFSContract` before it is registered.
public enum ProviderKind: String, CaseIterable, Sendable, Codable {
    /// Local disk (M1).
    case local
    /// SFTP over SSH (M3).
    case sftp
    /// FTP / FTPS (M3).
    case ftp
    /// SMB shares (M4).
    case smb
    /// WebDAV (M4).
    case webdav
    /// S3 and compatible stores: B2, R2, MinIO (M4).
    case s3
    /// Google Drive (M4).
    case googleDrive
    /// Dropbox (M4).
    case dropbox
    /// Archives browsed as folders (M6).
    case archive

    /// `true` for providers that need a network connection.
    public var isRemote: Bool {
        switch self {
        case .local, .archive: false
        case .sftp, .ftp, .smb, .webdav, .s3, .googleDrive, .dropbox: true
        }
    }
}

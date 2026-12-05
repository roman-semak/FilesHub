import Connections

extension ConnectionKind {
    /// The order of the protocol picker.
    static let pickerOrder: [ConnectionKind] = [
        .sftp, .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .smb, .s3, .googleDrive, .dropbox,
    ]

    /// Name shown in the protocol picker and read by VoiceOver.
    var displayName: String {
        switch self {
        case .sftp: "SFTP"
        case .ftp: "FTP"
        case .ftps: String(localized: "FTPS (explicit TLS)", bundle: .module)
        case .ftpsImplicit: String(localized: "FTPS (implicit TLS)", bundle: .module)
        case .webdav: "WebDAV"
        case .webdavs: String(localized: "WebDAV (HTTPS)", bundle: .module)
        case .smb: String(localized: "SMB (Windows/Mac file sharing)", bundle: .module)
        case .s3: String(localized: "Amazon S3 or compatible", bundle: .module)
        case .googleDrive: "Google Drive"
        case .dropbox: "Dropbox"
        }
    }

    /// Short service name, e.g. for a server that has no name yet.
    var serviceName: String {
        switch self {
        case .s3: "S3"
        case .googleDrive: "Google Drive"
        case .dropbox: "Dropbox"
        case .smb: "SMB"
        case .webdav, .webdavs: "WebDAV"
        case .sftp: "SFTP"
        case .ftp, .ftps, .ftpsImplicit: "FTP"
        }
    }

    /// SF Symbol for the sidebar: a cloud for cloud services, a network drive for SMB, a server otherwise.
    var systemImage: String {
        switch self {
        case .googleDrive, .dropbox: "cloud"
        case .smb: "externaldrive.connected.to.line.below"
        case .sftp, .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .s3: "server.rack"
        }
    }
}

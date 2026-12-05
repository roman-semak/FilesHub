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

    /// The port used when the profile doesn't set one.
    public var defaultPort: Int {
        switch self {
        case .sftp: 22
        case .ftp, .ftps: 21
        case .ftpsImplicit: 990
        }
    }

    /// URL scheme shown to the user, e.g. in the path bar.
    public var scheme: String {
        switch self {
        case .sftp: "sftp"
        case .ftp: "ftp"
        case .ftps, .ftpsImplicit: "ftps"
        }
    }
}

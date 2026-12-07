import Foundation

/// Errors of the archive provider and encoder (ADR 0015). No case ever carries a password.
public enum ArchiveError: Error, Sendable, LocalizedError, Equatable {
    /// The file is not an archive libarchive understands, or it is damaged.
    case unreadable(name: String, reason: String)
    /// The entry or archive is password-protected and no password was given.
    case encrypted(name: String)
    /// The password doesn't decrypt the archive.
    case wrongPassword(name: String)
    /// The archive uses encryption libarchive can't decrypt (7z, rar, encrypted 7z headers).
    case unsupportedEncryption(name: String)
    /// The archive changed on disk since it was opened.
    case changedOnDisk(name: String)
    /// libarchive refused to write the archive.
    case writeFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case let .unreadable(name, reason):
            String(localized: "“\(name)” can’t be read as an archive: \(reason)", bundle: .module)
        case let .encrypted(name):
            String(
                localized: "“\(name)” is password-protected and can’t be read without its password.",
                bundle: .module
            )
        case let .wrongPassword(name):
            String(localized: "The password for “\(name)” is wrong.", bundle: .module)
        case let .unsupportedEncryption(name):
            String(
                localized: """
                “\(name)” is encrypted in a way DualPane can’t open. \
                Only encrypted zip archives are supported.
                """,
                bundle: .module
            )
        case let .changedOnDisk(name):
            String(localized: "The archive “\(name)” changed on disk. Open it again.", bundle: .module)
        case let .writeFailed(reason):
            String(localized: "The archive couldn’t be written: \(reason)", bundle: .module)
        }
    }
}

import Foundation

/// Errors of the archive provider and encoder (ADR 0015).
public enum ArchiveError: Error, Sendable, LocalizedError, Equatable {
    /// The file is not an archive libarchive understands, or it is damaged.
    case unreadable(name: String, reason: String)
    /// The entry is encrypted; DualPane doesn't ask for archive passwords.
    case encrypted(name: String)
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
                localized: "“\(name)” is encrypted. Password-protected archives aren’t supported yet.",
                bundle: .module
            )
        case let .changedOnDisk(name):
            String(localized: "The archive “\(name)” changed on disk. Open it again.", bundle: .module)
        case let .writeFailed(reason):
            String(localized: "The archive couldn’t be written: \(reason)", bundle: .module)
        }
    }
}

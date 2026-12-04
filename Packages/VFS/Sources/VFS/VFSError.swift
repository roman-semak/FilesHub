import Core
import Foundation

/// Errors thrown by ``FileSystemProvider`` implementations.
public enum VFSError: Error, Sendable, LocalizedError {
    /// No entry at the path.
    case notFound(VFSPath)
    /// The destination already exists.
    case alreadyExists(VFSPath)
    /// A directory was expected.
    case notADirectory(VFSPath)
    /// A file was expected.
    case isADirectory(VFSPath)
    /// A non-recursive delete of a non-empty directory.
    case directoryNotEmpty(VFSPath)
    /// A directory cannot be moved into itself or one of its subfolders.
    case cannotMoveIntoItself(VFSPath)
    /// The OS refused access, e.g. because the app has no Full Disk Access.
    case permissionDenied(VFSPath)
    /// Source and destination are on different volumes, so a rename is impossible. The operation
    /// engine falls back to copy + delete.
    case crossDevice(from: VFSPath, to: VFSPath)
    /// The provider does not support this operation (see ``ProviderCapabilities``).
    case unsupported(String)
    /// A ``FileWriter`` was used after `commit()` or `abort()`.
    case writerClosed
    /// The operation was cancelled.
    case cancelled
    /// A provider-specific failure. The underlying error is preserved for diagnostics.
    case underlying(path: VFSPath, error: any Error & Sendable)

    public var errorDescription: String? {
        switch self {
        case let .notFound(path):
            String(localized: "“\(path.name)” could not be found.", bundle: .module)
        case let .alreadyExists(path):
            String(localized: "An item named “\(path.name)” already exists.", bundle: .module)
        case let .notADirectory(path):
            String(localized: "“\(path.name)” is not a folder.", bundle: .module)
        case let .isADirectory(path):
            String(localized: "“\(path.name)” is a folder.", bundle: .module)
        case let .directoryNotEmpty(path):
            String(localized: "The folder “\(path.name)” is not empty.", bundle: .module)
        case let .cannotMoveIntoItself(path):
            String(localized: "“\(path.name)” cannot be moved into itself.", bundle: .module)
        case let .permissionDenied(path):
            String(localized: "You don’t have permission to access “\(path.name)”.", bundle: .module)
        case let .crossDevice(from, _):
            String(localized: "“\(from.name)” is on a different volume and can’t be renamed there.", bundle: .module)
        case let .unsupported(operation):
            String(localized: "This location does not support “\(operation)”.", bundle: .module)
        case .writerClosed:
            String(localized: "The file is already closed.", bundle: .module)
        case .cancelled:
            String(localized: "The operation was cancelled.", bundle: .module)
        case let .underlying(path, error):
            String(
                localized: "“\(path.name)”: \(error.localizedDescription)",
                bundle: .module
            )
        }
    }
}

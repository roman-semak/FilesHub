import Core
import Foundation
import VFS

extension VFSError {
    /// Maps an `errno` value from a syscall on `path` to a ``VFSError``.
    static func posix(_ code: Int32, path: VFSPath) -> VFSError {
        switch code {
        case ENOENT: .notFound(path)
        case EEXIST: .alreadyExists(path)
        case ENOTDIR: .notADirectory(path)
        case EISDIR: .isADirectory(path)
        case ENOTEMPTY: .directoryNotEmpty(path)
        case EACCES, EPERM: .permissionDenied(path)
        case ECANCELED: .cancelled
        default: .underlying(path: path, error: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO))
        }
    }

    /// The current `errno` for a failed syscall on `path`.
    static func lastPOSIX(path: VFSPath) -> VFSError {
        posix(errno, path: path)
    }

    /// Maps an error thrown by `FileManager` (a `CocoaError` wrapping a POSIX code) to a ``VFSError``.
    static func fileManager(_ error: any Error, path: VFSPath) -> VFSError {
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain
        {
            return posix(Int32(underlying.code), path: path)
        }
        switch CocoaError.Code(rawValue: nsError.code) {
        case .fileNoSuchFile, .fileReadNoSuchFile: return .notFound(path)
        case .fileReadNoPermission, .fileWriteNoPermission: return .permissionDenied(path)
        default: return .underlying(path: path, error: CocoaError(CocoaError.Code(rawValue: nsError.code)))
        }
    }
}

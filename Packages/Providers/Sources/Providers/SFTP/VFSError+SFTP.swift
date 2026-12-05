import Citadel
import Core
import Foundation
import NIOCore
import VFS

extension VFSError {
    /// Maps an error from Citadel/NIO for an operation on `path` to a ``VFSError``.
    static func sftp(_ error: any Error, path: VFSPath) -> VFSError {
        switch error {
        case let error as VFSError:
            error
        case is CancellationError:
            .cancelled
        case let error as RemoteError:
            .underlying(path: path, error: error)
        case let error as SFTPError:
            sftpError(error, path: path)
        case let status as SFTPMessage.Status:
            // Citadel throws most server refusals as the bare status message.
            statusError(status, path: path)
        case is ChannelError, is IOError:
            // IOError: the socket failed (e.g. "connection reset by peer").
            .underlying(path: path, error: RemoteError.connectionLost)
        default:
            .underlying(path: path, error: RemoteError.protocolError(String(describing: type(of: error))))
        }
    }

    private static func sftpError(_ error: SFTPError, path: VFSPath) -> VFSError {
        switch error {
        case let .errorStatus(status):
            statusError(status, path: path)
        case .connectionClosed, .noResponseTarget, .missingResponse:
            .underlying(path: path, error: RemoteError.connectionLost)
        default:
            .underlying(path: path, error: RemoteError.protocolError(String(describing: error)))
        }
    }

    private static func statusError(_ status: SFTPMessage.Status, path: VFSPath) -> VFSError {
        switch status.errorCode {
        case .noSuchFile: .notFound(path)
        case .permissionDenied: .permissionDenied(path)
        case .noConnection, .connectionLost: .underlying(path: path, error: RemoteError.connectionLost)
        case .unsupportedOperation: .unsupported(status.message)
        default: .underlying(path: path, error: RemoteError.serverFailure(status.message))
        }
    }

    /// Whether this is "the item doesn't exist".
    var isNotFound: Bool {
        if case .notFound = self {
            return true
        }
        return false
    }
}

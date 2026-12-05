import Core
import Foundation
import VFS

extension GoogleDriveFailure {
    /// The error for a call on `path`.
    func vfsError(_ path: VFSPath) -> any Error {
        switch self {
        case let .status(code, reason, message):
            Self.statusError(code, reason: reason, message: message, path)
        case .rateLimited:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Google Drive is busy. Try again in a few minutes.", bundle: .module
            )))
        case .transport:
            VFSError.underlying(path: path, error: RemoteError.connectionLost)
        case let .malformed(message):
            VFSError.underlying(path: path, error: RemoteError.protocolError(message))
        case .integrity:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Google Drive stored different bytes than were sent.", bundle: .module
            )))
        }
    }

    private static func statusError(_ code: Int, reason: String?, message: String?, _ path: VFSPath) -> any Error {
        switch (code, reason) {
        case (404, _):
            VFSError.notFound(path)
        // Still 401 after the session refreshed its token: the app's access was revoked.
        case (401, _):
            VFSError.underlying(path: path, error: RemoteError.authenticationFailed)
        case (403, "storageQuotaExceeded"), (403, "quotaExceeded"):
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Your Google Drive is full.", bundle: .module
            )))
        case (403, _):
            VFSError.permissionDenied(path)
        case (400, _):
            VFSError.underlying(path: path, error: RemoteError.protocolError(message ?? "HTTP 400"))
        default:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(message ?? "HTTP \(code)"))
        }
    }
}

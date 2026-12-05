import Core
import Foundation
import VFS

extension DropboxFailure {
    /// The error for a call on `path`.
    func vfsError(_ path: VFSPath) -> any Error {
        switch self {
        case let .api(summary):
            Self.apiError(summary, path)
        case let .status(code, text):
            Self.statusError(code, text, path)
        case .rateLimited:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Dropbox is busy. Try again in a few minutes.", bundle: .module
            )))
        case .transport:
            VFSError.underlying(path: path, error: RemoteError.connectionLost)
        case let .malformed(message):
            VFSError.underlying(path: path, error: RemoteError.protocolError(message))
        case .integrity:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Dropbox stored different bytes than were sent. The upload was not kept.", bundle: .module
            )))
        }
    }

    private static func apiError(_ summary: String, _ path: VFSPath) -> any Error {
        let failure = DropboxFailure.api(summary)
        let has = failure.mentions
        if has("not_found") {
            return VFSError.notFound(path)
        }
        if has("not_folder") {
            return VFSError.notADirectory(path)
        }
        if has("not_file") {
            return VFSError.isADirectory(path)
        }
        if has("conflict") {
            return VFSError.alreadyExists(path)
        }
        if has("duplicated_or_nested_paths") || has("cant_move_folder_into_itself") {
            return VFSError.cannotMoveIntoItself(path)
        }
        if has("no_write_permission") || has("no_permission") || has("restricted_content") || has("team_folder") {
            return VFSError.permissionDenied(path)
        }
        if has("content_hash_mismatch") {
            return DropboxFailure.integrity.vfsError(path)
        }
        if has("insufficient_space") {
            return VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Your Dropbox is full.", bundle: .module
            )))
        }
        if has("disallowed_name") || has("malformed_path") {
            return VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "Dropbox doesn’t allow this name.", bundle: .module
            )))
        }
        return VFSError.underlying(path: path, error: RemoteError.serverFailure(summary))
    }

    private static func statusError(_ code: Int, _ text: String?, _ path: VFSPath) -> any Error {
        switch code {
        // Still 401 after the session refreshed its token: the app's access was revoked.
        case 401: VFSError.underlying(path: path, error: RemoteError.authenticationFailed)
        case 403: VFSError.permissionDenied(path)
        case 400: VFSError.underlying(path: path, error: RemoteError.protocolError(text ?? "HTTP 400"))
        default: VFSError.underlying(path: path, error: RemoteError.serverFailure("HTTP \(code)"))
        }
    }
}

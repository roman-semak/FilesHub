import CCurl
import Core
import Foundation
import VFS

/// A failed curl request: curl's code, the server's last reply code and curl's message.
struct FTPFailure: Error, Sendable {
    let curlCode: Int
    let reply: Int
    let message: String
    /// The server certificate, when the request asked for it (`CURLOPT_CERTINFO`).
    let certificate: Data?

    init(_ code: CURLcode, reply: Int, message: String, certificate: Data? = nil) {
        curlCode = Int(code.rawValue)
        self.reply = reply
        self.message = message
        self.certificate = certificate
    }

    var isLoginDenied: Bool {
        curlCode == Int(CURLE_LOGIN_DENIED.rawValue) || reply == 530
    }

    var isUntrustedCertificate: Bool {
        curlCode == Int(CURLE_PEER_FAILED_VERIFICATION.rawValue)
    }

    var isPinMismatch: Bool {
        curlCode == Int(CURLE_SSL_PINNEDPUBKEYNOTMATCH.rawValue)
    }

    var isCancelled: Bool {
        curlCode == Int(CURLE_ABORTED_BY_CALLBACK.rawValue)
    }

    /// 500–504: the server doesn't know or support the command (e.g. no MLSD/MLST).
    var isUnsupportedCommand: Bool {
        (500 ... 504).contains(reply)
    }

    /// 550: "file unavailable" — not found, no permission, not a folder… callers check which.
    var isFileUnavailable: Bool {
        reply == 550 || reply == 450
    }

    /// Whether the control connection can be used for the next request after a request failed
    /// with `code`. Yes only when the server refused a command and curl read the whole reply.
    /// After anything else (a transfer we stopped early, a reset, a timeout) a reply may still be
    /// unread, and the next request would take it for the answer to its own command: a stale
    /// `226` read as the reply to `TYPE`, then `TYPE`'s `200` as the reply to `EPSV` —
    /// "Bad PASV/EPSV response: 200" (ADR 0008).
    static func leavesConnectionInSync(_ code: CURLcode) -> Bool {
        switch code {
        case CURLE_QUOTE_ERROR, CURLE_REMOTE_FILE_NOT_FOUND, CURLE_FTP_COULDNT_RETR_FILE, CURLE_REMOTE_ACCESS_DENIED:
            true
        default:
            false
        }
    }

    /// The connection-level meaning, if any.
    var remoteError: RemoteError? {
        switch CURLcode(UInt32(curlCode)) {
        case CURLE_COULDNT_RESOLVE_HOST, CURLE_COULDNT_CONNECT, CURLE_OPERATION_TIMEDOUT:
            .unreachable(message)
        case CURLE_LOGIN_DENIED:
            .authenticationFailed
        case CURLE_PEER_FAILED_VERIFICATION:
            .serverNotTrusted
        case CURLE_SSL_PINNEDPUBKEYNOTMATCH:
            .hostKeyChanged
        case CURLE_SEND_ERROR, CURLE_RECV_ERROR, CURLE_GOT_NOTHING, CURLE_FTP_ACCEPT_TIMEOUT,
             // "Transfer closed with N bytes remaining": the server dropped the data connection.
             CURLE_PARTIAL_FILE:
            .connectionLost
        case CURLE_FTP_WEIRD_PASV_REPLY, CURLE_WEIRD_SERVER_REPLY:
            // A reply that doesn't fit the command: the control connection is out of sync. It is
            // dropped (``leavesConnectionInSync(_:)``); a retry runs on a fresh one.
            .connectionLost
        case CURLE_USE_SSL_FAILED:
            .protocolError(String(localized: "The server doesn’t support TLS", bundle: .module))
        default:
            reply == 421 ? .connectionLost : nil
        }
    }

    /// Best-effort mapping for an operation on `path`. Ambiguous 550s are resolved by callers.
    func vfsError(path: VFSPath) -> VFSError {
        if isCancelled {
            return .cancelled
        }
        if let remoteError {
            return .underlying(path: path, error: remoteError)
        }
        if isFileUnavailable {
            return .notFound(path)
        }
        if reply == 553 || reply == 552 {
            return .underlying(path: path, error: RemoteError.serverFailure(message))
        }
        if isUnsupportedCommand {
            return .unsupported(message)
        }
        return .underlying(path: path, error: RemoteError.serverFailure(message))
    }
}

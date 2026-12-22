import CCurl
import Core
import Foundation

/// Everything curl needs to reach one FTP server, including the login and (for FTPS) the
/// pinned certificate key. Lives in memory only: the password must never be persisted.
struct FTPServer: Sendable {
    enum Security: Sendable {
        case none, explicit, implicit
    }

    var host: String
    var port: Int
    /// `nil` = anonymous.
    var user: String?
    var password: String?
    var security: Security
    /// `sha256//<base64>` of the server's public key, after the user trusted it.
    var pinnedKey: String?
    var connectTimeout: Int = 20

    /// FTP URL for `path`. The `%2F` makes the path absolute (plain `/a` is relative to the login
    /// folder in FTP URLs); directories end with `/` so curl lists them.
    func url(for path: VFSPath, directory: Bool = false) -> String {
        let scheme = security == .implicit ? "ftps" : "ftp"
        let host = host.contains(":") ? "[\(host)]" : host
        let encoded = path.components.map {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: "/;?#%")))
                ?? $0
        }
        var url = "\(scheme)://\(host):\(port)/%2F" + encoded.joined(separator: "/")
        if directory, !path.isRoot {
            url += "/"
        }
        if path.isRoot {
            url += "/"
        }
        return url
    }

    /// Applies connection options to a freshly reset handle.
    func configure(_ easy: CurlEasy, url: String, verifyTLS: Bool = true) {
        easy.set(CURLOPT_URL, url)
        easy.set(CURLOPT_NOSIGNAL, 1)
        easy.set(CURLOPT_CONNECTTIMEOUT, connectTimeout)
        // Abort a transfer that moves less than 1 byte/s for 60 s (a dead connection).
        easy.set(CURLOPT_LOW_SPEED_LIMIT, 1)
        easy.set(CURLOPT_LOW_SPEED_TIME, 60)
        easy.set(CURLOPT_TCP_KEEPALIVE, 1)
        // One cached connection per handle: a fresh connection (after a failure) closes the old one.
        easy.set(CURLOPT_MAXCONNECTS, 1)
        // NOCWD: send full paths in each command instead of walking folders with CWD.
        easy.set(CURLOPT_FTP_FILEMETHOD, Int(CURLFTPMETHOD_NOCWD.rawValue))
        if let user {
            easy.set(CURLOPT_USERNAME, user)
            easy.set(CURLOPT_PASSWORD, password ?? "")
        }
        if security == .explicit {
            easy.set(CURLOPT_USE_SSL, curlOptionValue(CURLUSESSL_ALL))
        }
        if security != .none {
            if let pinnedKey {
                // The user trusted this exact key: check the pin instead of the system trust store.
                easy.set(CURLOPT_SSL_VERIFYPEER, 0)
                easy.set(CURLOPT_SSL_VERIFYHOST, 0)
                easy.set(CURLOPT_PINNEDPUBLICKEY, pinnedKey)
            } else if !verifyTLS {
                easy.set(CURLOPT_SSL_VERIFYPEER, 0)
                easy.set(CURLOPT_SSL_VERIFYHOST, 0)
            }
        }
    }
}

/// libcurl's `CURLUSESSL_ALL` is an enum case in older SDKs (a struct with `rawValue` in Swift) and a plain
/// `3L` macro in newer ones (an `Int`). These two overloads accept both, so the code builds on either.
private func curlOptionValue<Value: RawRepresentable>(_ value: Value) -> Int where Value.RawValue: BinaryInteger {
    Int(value.rawValue)
}

private func curlOptionValue(_ value: some BinaryInteger) -> Int {
    Int(value)
}

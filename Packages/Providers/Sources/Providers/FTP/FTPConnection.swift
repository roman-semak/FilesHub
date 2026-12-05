import CCurl
import Core
import Foundation

/// One FTP control connection: a curl handle and the serial queue its blocking calls run on.
///
/// libcurl's easy API blocks the calling thread for the whole transfer, so it must not run on
/// Swift's cooperative thread pool. A `DispatchQueue` per connection is the exception CLAUDE.md
/// allows for wrapping a C API. `@unchecked Sendable`: the handle is only touched on `queue`.
final class FTPConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.dualpane.ftp.connection")
    private let easy: CurlEasy
    /// `false` after a request ended in a way that may leave unread replies on the control
    /// connection (see ``FTPFailure/leavesConnectionInSync``); the next request then opens a new
    /// one. Only touched on `queue`.
    private var isInSync = true

    init?() {
        guard let easy = CurlEasy() else { return nil }
        self.easy = easy
    }

    /// Configures and performs one request on the connection's queue.
    /// Cancelling the calling task aborts the transfer through curl's progress callback.
    func perform(
        _ server: FTPServer,
        url: String,
        verifyTLS: Bool = true,
        configure: @escaping @Sendable (CurlEasy) -> Void = { _ in },
        callbacks: @escaping @Sendable (CancelFlag) -> CurlEasy
            .Callbacks = { flag in .init(isCancelled: { flag.isSet }) },
        onCancel: @escaping @Sendable () -> Void = {}
    ) async throws -> FTPReply {
        let flag = CancelFlag()
        let easy = UncheckedBox(value: easy)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    let easy = easy.value
                    easy.reset()
                    server.configure(easy, url: url, verifyTLS: verifyTLS)
                    configure(easy)
                    if !self.isInSync {
                        easy.set(CURLOPT_FRESH_CONNECT, 1)
                    }
                    var lines: [String] = []
                    var requested = callbacks(flag)
                    let userHeader = requested.header
                    requested.header = { line in
                        lines.append(line)
                        userHeader?(line)
                    }
                    let code = easy.perform(requested)
                    self.isInSync = code == CURLE_OK || FTPFailure.leavesConnectionInSync(code)
                    if code == CURLE_OK {
                        continuation.resume(returning: FTPReply(lines: lines, certificate: easy.peerCertificate))
                    } else {
                        continuation.resume(throwing: FTPFailure(
                            code, reply: easy.responseCode, message: easy.errorMessage(code),
                            certificate: easy.peerCertificate
                        ))
                    }
                }
            }
        } onCancel: {
            flag.set()
            onCancel()
        }
    }
}

/// Control-channel lines of a finished request (and the peer certificate if it was requested).
struct FTPReply: Sendable {
    var lines: [String]
    var certificate: Data?
}

/// A few connections per server, so a listing doesn't wait behind a long upload.
/// Connections are kept open between requests (curl reconnects by itself if the server dropped one).
actor FTPConnectionPool {
    private let limit: Int
    private var idle: [FTPConnection] = []
    private var created = 0
    private var waiters: [CheckedContinuation<FTPConnection, Never>] = []

    init(limit: Int = 4) {
        self.limit = max(1, limit)
    }

    func acquire() async throws -> FTPConnection {
        if let connection = idle.popLast() {
            return connection
        }
        if created < limit {
            guard let connection = FTPConnection() else {
                throw RemoteError.protocolError("libcurl could not be initialised")
            }
            created += 1
            return connection
        }
        // All busy: wait for a release. A cancelled waiter still gets a connection and returns it.
        return await withCheckedContinuation { waiters.append($0) }
    }

    func release(_ connection: FTPConnection) {
        if waiters.isEmpty {
            idle.append(connection)
        } else {
            waiters.removeFirst().resume(returning: connection)
        }
    }

    /// Runs `body` with a connection and always gives it back.
    func with<T: Sendable>(_ body: (FTPConnection) async throws -> T) async throws -> T {
        let connection = try await acquire()
        do {
            let result = try await body(connection)
            release(connection)
            return result
        } catch {
            release(connection)
            throw error
        }
    }
}

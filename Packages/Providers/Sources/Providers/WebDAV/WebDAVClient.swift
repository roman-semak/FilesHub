import Connections
import Core
import Foundation
import os
import VFS

/// A failed WebDAV request, before it is mapped to a ``VFSError`` for a path.
enum WebDAVFailure: Error {
    /// The server answered with this status.
    case status(Int)
    /// The server's certificate was refused (see ``WebDAVSessionDelegate``).
    case untrustedCertificate(RejectedCertificate)
    /// The request didn't get an answer.
    case transport(URLError)
    /// The answer couldn't be understood.
    case malformed(String)
    /// The server reported success, but the result isn't where it should be.
    case misplaced
}

/// One URLSession for one server login. Builds URLs from paths and runs requests.
final class WebDAVClient: Sendable {
    let base: URL
    private let session: URLSession
    private let delegate: WebDAVSessionDelegate

    init(
        profile: ConnectionProfile,
        credentials: WebDAVCredentials,
        context: WebDAVConnectionContext,
        pins: Set<String>
    ) {
        var components = URLComponents()
        components.scheme = profile.kind == .webdav ? "http" : "https"
        components.host = profile.host
        components.port = profile.port
        components.path = "/"
        base = components.url ?? URL(fileURLWithPath: "/")
        delegate = WebDAVSessionDelegate(
            credentials: credentials, certificates: context.certificates, acceptedPins: pins
        )
        // Ephemeral: cookies, cache and the session's credentials stay in memory only.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = context.timeout
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// Ends the session; running requests are cancelled. URLSession holds its delegate until this.
    func invalidate() {
        session.invalidateAndCancel()
    }

    /// The URL of `path`. Each component is percent-encoded on its own, so `/`, `?` and `#` in
    /// names stay part of the name. Folders get a trailing slash, which most servers expect.
    func url(_ path: VFSPath, folder: Bool = false) -> URL {
        let unreserved =
            CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = path.components.map { $0.addingPercentEncoding(withAllowedCharacters: unreserved) ?? $0 }
        var text = "/" + encoded.joined(separator: "/")
        if folder, !path.isRoot {
            text += "/"
        }
        return URL(string: text, relativeTo: base)?.absoluteURL ?? base
    }

    /// Runs a request and returns the body. Statuses outside 2xx (and 207) throw ``WebDAVFailure/status(_:)``.
    @discardableResult
    func send(
        _ method: String, _ url: URL, headers: [String: String] = [:], body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await run { try await self.session.data(for: request) }
        return try (data, check(response))
    }

    /// Uploads a local file with `PUT`.
    func put(fileAt file: URL, to url: URL) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await run { try await self.session.upload(for: request, fromFile: file) }
        _ = try check(response)
    }

    /// Starts a `GET` whose body arrives through `receiver`.
    func download(_ url: URL, range: Range<Int64>?, receiver: WebDAVDownload) {
        var request = URLRequest(url: url)
        if let range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        let task = session.dataTask(with: request)
        // A per-task delegate gets the body as it streams; challenges still go to the session's delegate.
        task.delegate = receiver
        receiver.attach(task)
    }

    private func run<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as URLError {
            if let rejected = delegate.takeRejectedCertificate() {
                throw WebDAVFailure.untrustedCertificate(rejected)
            }
            if error.code == .cancelled {
                throw CancellationError()
            }
            throw WebDAVFailure.transport(error)
        }
    }

    private func check(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw WebDAVFailure.malformed("not HTTP") }
        guard (200 ..< 300).contains(http.statusCode) else { throw WebDAVFailure.status(http.statusCode) }
        return http
    }

    /// Whether `path` exists, by a `PROPFIND` with `Depth: 0`.
    func exists(_ path: VFSPath) async throws -> Bool {
        do {
            try await send("PROPFIND", url(path), headers: ["Depth": "0", "Content-Type": "application/xml"])
            return true
        } catch WebDAVFailure.status(404) {
            return false
        }
    }

    /// `MOVE` or `COPY`, then a check that the target really is there under its name. Some servers
    /// decode the `Destination` header before splitting it, so `a?b.txt` lands as `a`; that must
    /// be an error, not a silent success.
    func transfer(_ method: String, from source: URL, to target: VFSPath, folder: Bool, overwrite: Bool) async throws {
        try await send(method, source, headers: [
            "Destination": url(target, folder: folder).absoluteString,
            "Overwrite": overwrite ? "T" : "F",
            "Depth": folder ? "infinity" : "0",
        ])
        guard try await exists(target) else {
            throw WebDAVFailure.misplaced
        }
    }

    func takeRejectedCertificate() -> RejectedCertificate? {
        delegate.takeRejectedCertificate()
    }
}

extension WebDAVFailure {
    /// The error for a request on `path`. `parent` is reported for 409 (a missing parent folder).
    func vfsError(_ path: VFSPath) -> any Error {
        switch self {
        case let .status(code):
            Self.statusError(code, path)
        case .untrustedCertificate:
            VFSError.underlying(path: path, error: RemoteError.serverNotTrusted)
        case .transport:
            VFSError.underlying(path: path, error: RemoteError.connectionLost)
        case let .malformed(message):
            VFSError.underlying(path: path, error: RemoteError.protocolError(message))
        case .misplaced:
            VFSError.underlying(path: path, error: RemoteError.serverFailure(String(
                localized: "The server stored the item under a different name. Avoid “?” in names on this server.",
                bundle: .module
            )))
        }
    }

    private static func statusError(_ code: Int, _ path: VFSPath) -> any Error {
        switch code {
        case 401: VFSError.underlying(path: path, error: RemoteError.authenticationFailed)
        case 403: VFSError.permissionDenied(path)
        case 404, 410: VFSError.notFound(path)
        case 409: VFSError.notFound(path.parent ?? path)
        case 412: VFSError.alreadyExists(path)
        case 507: VFSError.underlying(path: path, error: RemoteError.serverFailure("insufficient storage"))
        default: VFSError.underlying(path: path, error: RemoteError.serverFailure("HTTP \(code)"))
        }
    }

    var isUnauthorized: Bool {
        if case .status(401) = self {
            return true
        }
        return false
    }
}

/// Receives one `GET` body and passes it on as `Data` chunks. If the server ignores the `Range`
/// header (answers 200 with the whole file), the requested slice is cut out here.
final class WebDAVDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // @unchecked: URLSession calls a task's delegate methods one at a time, on its own queue, so
    // the counters below are touched by one thread at a time. `task` is shared, hence the lock.
    private let task = OSAllocatedUnfairLock<URLSessionTask?>(initialState: nil)
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let path: VFSPath
    private let range: Range<Int64>?
    private var skip: Int64 = 0
    private var remaining: Int64 = .max
    private var failure: (any Error)?

    init(path: VFSPath, range: Range<Int64>?, continuation: AsyncThrowingStream<Data, Error>.Continuation) {
        self.path = path
        self.range = range
        self.continuation = continuation
    }

    /// Starts `task`, unless the reader already went away.
    func attach(_ task: URLSessionTask) {
        self.task.withLock { $0 = task }
        if cancelled.withLock({ $0 }) {
            task.cancel()
        } else {
            task.resume()
        }
    }

    /// Stops the download (the reader stopped reading).
    func cancel() {
        cancelled.withLock { $0 = true }
        task.withLock { $0 }?.cancel()
    }

    func urlSession(
        _: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            failure = WebDAVFailure.status(status).vfsError(path)
            return .cancel
        }
        if let range {
            remaining = range.isEmpty ? 0 : Int64(range.count)
            skip = status == 206 ? 0 : range.lowerBound
        }
        return .allow
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var chunk = data
        if skip > 0 {
            let dropped = min(Int64(chunk.count), skip)
            chunk = chunk.dropFirst(Int(dropped))
            skip -= dropped
        }
        if Int64(chunk.count) > remaining {
            chunk = chunk.prefix(Int(remaining))
        }
        remaining -= Int64(chunk.count)
        if !chunk.isEmpty {
            continuation.yield(Data(chunk))
        }
        if remaining == 0 {
            continuation.finish()
            dataTask.cancel()
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let failure {
            continuation.finish(throwing: failure)
        } else if let error, (error as? URLError)?.code != .cancelled {
            continuation.finish(throwing: VFSError.underlying(path: path, error: RemoteError.connectionLost))
        } else if error != nil, remaining != 0 {
            continuation.finish(throwing: CancellationError())
        } else {
            continuation.finish()
        }
    }
}

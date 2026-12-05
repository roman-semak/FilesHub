import Connections
import Foundation
import os

/// A failed Drive call, before it is mapped to a ``VFSError`` for a path.
enum GoogleDriveFailure: Error {
    /// An unsuccessful status, with Drive's error `reason` (e.g. `notFound`) and message.
    case status(Int, reason: String?, message: String?)
    /// Still rate-limited after all retries.
    case rateLimited
    /// The request didn't get an answer.
    case transport(URLError)
    /// The answer couldn't be understood.
    case malformed(String)
    /// The uploaded file's `md5Checksum` differs from the bytes that were sent.
    case integrity

    /// Whether this is a `404`.
    var isNotFound: Bool {
        if case .status(404, _, _) = self {
            return true
        }
        return false
    }
}

/// Sends Drive API v3 requests with the OAuth session's token.
///
/// Rate limits are retried after `Retry-After` (or a growing pause), up to
/// ``GoogleDriveTuning/maxRetries`` times: `429`, and `403` whose reason is `userRateLimitExceeded`
/// or `rateLimitExceeded` (Drive's older way of saying the same). Other statuses are not retried:
/// a change that the server may have made must not be made twice.
struct GoogleDriveClient: Sendable {
    private static let logger = Logger(subsystem: "app.dualpane", category: "gdrive")
    private static let rateLimitReasons: Set<String> = ["userRateLimitExceeded", "rateLimitExceeded"]

    let oauth: OAuthSession
    let endpoints: GoogleDriveEndpoints
    let tuning: GoogleDriveTuning
    let sleep: @Sendable (Duration) async throws -> Void

    // MARK: URLs

    /// A metadata URL. `supportsAllDrives` lets calls work on items in shared drives too.
    func api(_ path: String, _ query: [String: String] = [:]) -> URL {
        GoogleDriveAPI.url(endpoints.api, path, query.merging(["supportsAllDrives": "true"]) { $1 })
    }

    /// An upload URL.
    func upload(_ path: String, _ query: [String: String] = [:]) -> URL {
        GoogleDriveAPI.url(endpoints.upload, path, query.merging(["supportsAllDrives": "true"]) { $1 })
    }

    // MARK: Calls

    /// Sends a request with an optional JSON body and decodes the answer.
    func call<Result: Decodable>(
        _ method: String, _ url: URL, json body: (any Encodable)? = nil, as _: Result.Type
    ) async throws -> Result {
        try await decode(call(method, url, json: body), as: Result.self)
    }

    /// Sends a request with an optional JSON body and returns the raw answer.
    @discardableResult
    func call(_ method: String, _ url: URL, json body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try GoogleDriveAPI.encoder.encode(body)
        }
        return try await perform(request).0
    }

    func decode<Result: Decodable>(_ data: Data, as _: Result.Type) throws -> Result {
        do {
            return try GoogleDriveAPI.decoder.decode(Result.self, from: data)
        } catch {
            throw GoogleDriveFailure.malformed("unreadable \(Result.self)")
        }
    }

    // MARK: Sending and retrying

    /// Sends `request`, retrying rate limits. `accept` says which statuses are answers (2xx by default).
    func perform(
        _ request: URLRequest, accept: (Int) -> Bool = { (200 ..< 300).contains($0) }
    ) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let (data, response) = try await send(request)
            if accept(response.statusCode) {
                return (data, response)
            }
            let body = try? GoogleDriveAPI.decoder.decode(DriveErrorBody.self, from: data)
            let limited = response.statusCode == 429
                || (response.statusCode == 403 && body?.reason.map(Self.rateLimitReasons.contains) == true)
            guard limited else {
                throw GoogleDriveFailure.status(response.statusCode, reason: body?.reason, message: body?.error.message)
            }
            guard attempt < tuning.maxRetries else { throw GoogleDriveFailure.rateLimited }
            attempt += 1
            let delay = retryDelay(response, attempt: attempt)
            Self.logger.notice("Drive is rate-limiting (HTTP \(response.statusCode)); retry \(attempt) in \(delay)")
            try await sleep(delay)
        }
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await oauth.send(request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw GoogleDriveFailure.transport(error)
        }
    }

    /// `Retry-After` seconds when given (capped), otherwise 1, 2, 4… seconds.
    private func retryDelay(_ response: HTTPURLResponse, attempt: Int) -> Duration {
        let given = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        let seconds = given ?? Double(1 << min(attempt - 1, 6))
        return min(.milliseconds(Int(max(seconds, 0) * 1000)), tuning.maxRetryDelay)
    }
}

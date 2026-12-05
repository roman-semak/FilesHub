import Connections
import Foundation
import os

/// A failed Dropbox call, before it is mapped to a ``VFSError`` for a path.
enum DropboxFailure: Error {
    /// `409`: the call's own error, as Dropbox's `error_summary` (e.g. `path/not_found/..`).
    case api(String)
    /// Any other unsuccessful status, with the body when it is text.
    case status(Int, String?)
    /// Still rate-limited after all retries.
    case rateLimited
    /// The request didn't get an answer.
    case transport(URLError)
    /// The answer couldn't be understood.
    case malformed(String)
    /// The uploaded file's `content_hash` differs from what was sent.
    case integrity

    /// Whether the summary names this tag anywhere, e.g. `not_found` in `path/not_found/..`.
    func mentions(_ tag: String) -> Bool {
        guard case let .api(summary) = self else { return false }
        return summary.split(separator: "/").contains { $0 == tag }
    }
}

/// Sends Dropbox API v2 requests with the OAuth session's token.
///
/// - Metadata calls ("RPC") post JSON to the API host.
/// - Content calls put their arguments in the `Dropbox-API-Arg` header and the bytes in the body.
/// - `429` and `503` are retried after `Retry-After` (or a growing pause), up to
///   ``DropboxTuning/maxRetries`` times. Other statuses are not retried: a write that the server
///   may have done must not be done twice.
struct DropboxClient: Sendable {
    private static let logger = Logger(subsystem: "app.dualpane", category: "dropbox")

    let oauth: OAuthSession
    let endpoints: DropboxEndpoints
    let tuning: DropboxTuning
    let sleep: @Sendable (Duration) async throws -> Void

    // MARK: Calls

    /// Calls `route` (e.g. `files/get_metadata`) and decodes the answer.
    func rpc<Result: Decodable>(
        _ route: String, _ argument: some Encodable, as _: Result.Type
    ) async throws -> Result {
        try await decode(rpc(route, argument), as: Result.self)
    }

    /// Calls `route` and returns the raw answer.
    @discardableResult
    func rpc(_ route: String, _ argument: some Encodable) async throws -> Data {
        var request = URLRequest(url: endpoints.api.appending(path: route))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try DropboxAPI.encoder.encode(argument)
        return try await perform(request).0
    }

    /// Calls a route without arguments (the body is JSON `null`).
    @discardableResult
    func rpc(_ route: String) async throws -> Data {
        var request = URLRequest(url: endpoints.api.appending(path: route))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("null".utf8)
        return try await perform(request).0
    }

    /// Sends `body` to an upload route and decodes the answer.
    func upload<Result: Decodable>(
        _ route: String, _ argument: some Encodable, body: Data, as _: Result.Type
    ) async throws -> Result {
        var request = try contentRequest(route, argument)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await decode(perform(request).0, as: Result.self)
    }

    /// Downloads `range` of the file at `path` (a path or `rev:…`).
    func download(_ path: String, range: Range<Int64>) async throws -> Data {
        var request = try contentRequest("files/download", DropboxPathArg(path: path))
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await perform(request)
        // A server that ignores Range sends the whole file with 200: keep only the part asked for.
        if response.statusCode == 200, data.count > range.count {
            let start = Int(min(range.lowerBound, Int64(data.count)))
            return data.subdata(in: start ..< min(start + range.count, data.count))
        }
        return data
    }

    private func contentRequest(_ route: String, _ argument: some Encodable) throws -> URLRequest {
        var request = URLRequest(url: endpoints.content.appending(path: route))
        request.httpMethod = "POST"
        try request.setValue(DropboxAPI.headerJSON(argument), forHTTPHeaderField: "Dropbox-API-Arg")
        return request
    }

    private func decode<Result: Decodable>(_ data: Data, as _: Result.Type) throws -> Result {
        do {
            return try DropboxAPI.decoder.decode(Result.self, from: data)
        } catch {
            throw DropboxFailure.malformed("unreadable \(Result.self)")
        }
    }

    // MARK: Sending and retrying

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let (data, response) = try await send(request)
            switch response.statusCode {
            case 200 ..< 300:
                return (data, response)
            case 409:
                let body = try? DropboxAPI.decoder.decode(DropboxErrorBody.self, from: data)
                throw DropboxFailure.api(body?.errorSummary ?? "")
            case 429, 503:
                guard attempt < tuning.maxRetries else { throw DropboxFailure.rateLimited }
                attempt += 1
                let delay = retryDelay(response, attempt: attempt)
                Self.logger.notice("Dropbox is busy (HTTP \(response.statusCode)); retry \(attempt) in \(delay)")
                try await sleep(delay)
            default:
                throw DropboxFailure.status(response.statusCode, String(data: data.prefix(500), encoding: .utf8))
            }
        }
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await oauth.send(request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw DropboxFailure.transport(error)
        }
    }

    /// `Retry-After` seconds when given (capped), otherwise 1, 2, 4… seconds.
    private func retryDelay(_ response: HTTPURLResponse, attempt: Int) -> Duration {
        let given = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        let seconds = given ?? Double(1 << min(attempt - 1, 6))
        return min(.milliseconds(Int(max(seconds, 0) * 1000)), tuning.maxRetryDelay)
    }
}

import Foundation
import os

/// The app's ``PluginHTTPTransport``: one ephemeral `URLSession` per plugin with no cookie store,
/// no credential store and no cache, TLS 1.2+, no automatic redirects and a body size limit.
public final class URLSessionPluginTransport: PluginHTTPTransport {
    private let session: URLSession

    /// Creates a transport.
    /// - Parameter protocolClasses: extra `URLProtocol`s (tests answer requests with a stub).
    public init(protocolClasses: [AnyClass] = []) {
        let configuration = URLSessionConfiguration.ephemeral
        // Nothing shared with the rest of the app or between requests: no cookies, no saved
        // passwords, no cache. A plugin's requests carry exactly what the script and its secrets say.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        if !protocolClasses.isEmpty {
            configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        }
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func send(_ request: PluginHTTPRequest, maxResponseBytes: Int) async throws -> PluginHTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.httpShouldHandleCookies = false
        let components = request.timeout.components
        urlRequest.timeoutInterval = max(1, Double(components.seconds))
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let delegate = TransportTaskDelegate(limit: maxResponseBytes)
        let task = session.dataTask(with: urlRequest)
        // A per-task delegate (macOS 12+) gets this task's redirects, challenges and data.
        task.delegate = delegate
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(task, continuation: continuation)
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Collects one task's response, stops it past the size limit, refuses redirects (the fetcher
/// follows them itself after checking the target) and answers no login challenge.
private final class TransportTaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// `@unchecked Sendable`: URLSession calls the delegate on its own queue; the state is guarded by `state`.
    private struct State {
        var continuation: CheckedContinuation<PluginHTTPResponse, any Error>?
        var response: HTTPURLResponse?
        var body = Data()
        var failure: PluginNetworkError?
    }

    private let limit: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(limit: Int) {
        self.limit = limit
    }

    func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<PluginHTTPResponse, any Error>) {
        state.withLock { $0.continuation = continuation }
        task.resume()
    }

    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // `nil` stops here and hands the 3xx response to the fetcher.
        completionHandler(nil)
    }

    func urlSession(
        _: URLSession, task _: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Server trust is checked by the system as usual (no exceptions for plugins); any login
        // challenge is declined, so the script sees the 401 instead of a saved password being used.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func urlSession(
        _: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let tooLarge = (http?.expectedContentLength ?? -1) > Int64(limit)
        state.withLock {
            $0.response = http
            if tooLarge {
                $0.failure = .responseTooLarge(limit)
            }
        }
        completionHandler(tooLarge ? .cancel : .allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let exceeded = state.withLock { state -> Bool in
            guard state.body.count + data.count <= limit else {
                state.failure = .responseTooLarge(limit)
                return true
            }
            state.body.append(data)
            return false
        }
        if exceeded {
            dataTask.cancel()
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result) = state.withLock { state -> (
            CheckedContinuation<PluginHTTPResponse, any Error>?,
            Result<PluginHTTPResponse, any Error>
        ) in
            let continuation = state.continuation
            state.continuation = nil
            if let failure = state.failure {
                return (continuation, .failure(failure))
            }
            if let error {
                let cancelled = (error as? URLError)?.code == .cancelled
                return (continuation, .failure(cancelled ? PluginNetworkError.cancelled : Self.describe(error)))
            }
            guard let response = state.response else {
                return (continuation, .failure(PluginNetworkError.transport("no response")))
            }
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, field in
                if let name = field.key as? String, let value = field.value as? String {
                    result[name] = value
                }
            }
            return (continuation, .success(PluginHTTPResponse(
                status: response.statusCode, headers: headers, body: state.body
            )))
        }
        continuation?.resume(with: result)
    }

    /// The system's description without the URL (it may carry query parameters).
    private static func describe(_ error: any Error) -> PluginNetworkError {
        guard let urlError = error as? URLError else { return .transport(String(describing: type(of: error))) }
        if urlError.code == .timedOut {
            return .timedOut
        }
        return .transport("URLError \(urlError.code.rawValue)")
    }
}

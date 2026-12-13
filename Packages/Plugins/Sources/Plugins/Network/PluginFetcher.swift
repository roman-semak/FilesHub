import Foundation

/// Runs one `dualpane.fetch` on the Swift side (ADR 0019): checks the method, headers and body,
/// checks every URL (the first and each redirect) against the allow-list, fills in secrets only
/// for hosts the secret is bound to, follows at most ``PluginLimits/maxRedirects`` redirects, and
/// enforces the overall time limit and cancellation. Nothing here is logged.
public struct PluginFetcher: Sendable {
    /// Status codes that redirect.
    static let redirectStatuses: Set<Int> = [301, 302, 303, 307, 308]

    let policy: PluginNetworkPolicy
    /// Declared secret id → the hosts it may be sent to.
    let secretHosts: [String: Set<PluginHost>]
    let secrets: any PluginSecretSource
    let transport: any PluginHTTPTransport
    let limits: PluginLimits

    /// Creates the fetcher of one plugin.
    /// - Parameter secrets: the plugin's own secrets (bound to its id by the host).
    public init(
        manifest: PluginManifest, transport: any PluginHTTPTransport, secrets: any PluginSecretSource,
        limits: PluginLimits
    ) {
        policy = PluginNetworkPolicy(hosts: manifest.hosts)
        secretHosts = Dictionary(manifest.secrets.map { ($0.id, $0.hosts) }) { first, _ in first }
        self.secrets = secrets
        self.transport = transport
        self.limits = limits
    }

    /// Sends `request`, following allowed redirects.
    /// - Throws: ``PluginNetworkError``; ``PluginNetworkError/cancelled`` when the task is cancelled.
    public func fetch(_ request: PluginFetchRequest) async throws(PluginNetworkError) -> PluginFetchResponse {
        do {
            return try await Self.withDeadline(limits.fetchTimeout) { try await run(request) }
        } catch let error as PluginNetworkError {
            throw error
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .transport(error.localizedDescription)
        }
    }

    private func run(_ request: PluginFetchRequest) async throws -> PluginFetchResponse {
        var method = try Self.method(request.method)
        try Self.checkHeaders(request.headers)
        let template = try Template(request, declared: Set(secretHosts.keys), limit: limits.maxRequestBytes)
        var current = try policy.check(request.url)
        var values: [String: String] = [:]
        var body = template.body
        var headers = request.headers
        for hop in 0 ... limits.maxRedirects {
            try await load(template.secretIDs, for: current.host, into: &values)
            let http = try PluginHTTPRequest(
                url: current.url, method: method, headers: template.fill(headers, with: values),
                body: template.fill(body, with: values), timeout: limits.fetchTimeout
            )
            try Task.checkCancellation()
            let response = try await transport.send(http, maxResponseBytes: limits.maxResponseBytes)
            guard response.body.count <= limits.maxResponseBytes else {
                throw PluginNetworkError.responseTooLarge(limits.maxResponseBytes)
            }
            guard request.followsRedirects, Self.redirectStatuses.contains(response.status),
                  let location = response.headers["location"]
            else {
                var cleaned = response
                cleaned.headers["set-cookie"] = nil
                return PluginFetchResponse(response: cleaned, url: current.url)
            }
            guard hop < limits.maxRedirects else { throw PluginNetworkError.tooManyRedirects }
            guard let next = URL(string: location, relativeTo: current.url)?.absoluteURL else {
                throw PluginNetworkError.invalidURL
            }
            // Every hop is checked like the first URL: https only, allowed hosts only.
            current = try policy.check(next)
            // Like browsers: 303 always, and 301/302 after a POST, continue as a GET without a body.
            if response.status == 303 || (response.status != 307 && response.status != 308 && method == "POST") {
                method = method == "HEAD" ? "HEAD" : "GET"
                body = nil
                headers = headers.filter { $0.key.lowercased() != "content-type" }
            }
        }
        throw PluginNetworkError.tooManyRedirects
    }

    /// Loads the secrets the request uses, after checking each may go to `host`.
    private func load(_ ids: Set<String>, for host: PluginHost, into values: inout [String: String]) async throws {
        for id in ids.sorted() {
            guard secretHosts[id]?.contains(host) == true else {
                throw PluginNetworkError.secretNotAllowed(secret: id, host: host.description)
            }
            if values[id] == nil {
                guard let value = try await secrets.value(of: id), !value.isEmpty else {
                    throw PluginNetworkError.secretMissing(id)
                }
                values[id] = value
            }
        }
    }

    /// Runs `operation`, failing with ``PluginNetworkError/timedOut`` after `limit`.
    static func withDeadline<T: Sendable>(
        _ limit: Duration, _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: limit)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else { throw PluginNetworkError.timedOut }
            return value
        }
    }
}

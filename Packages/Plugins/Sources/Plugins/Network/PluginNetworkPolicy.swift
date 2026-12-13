import Foundation

/// The allow-list check: a URL may be used only if it is `https`, has no user name or password,
/// and its host and port are exactly one of the manifest's ``PluginHost``s. Applied to the first
/// URL and to every redirect (ADR 0019).
public struct PluginNetworkPolicy: Sendable, Equatable {
    /// The allowed hosts.
    public let hosts: Set<PluginHost>

    /// Creates a policy for `hosts`.
    public init(hosts: Set<PluginHost>) {
        self.hosts = hosts
    }

    /// The URL `text` names, if it is allowed.
    /// - Throws: ``PluginNetworkError`` naming why not.
    public func check(_ text: String) throws(PluginNetworkError) -> (url: URL, host: PluginHost) {
        guard let url = URL(string: text) else { throw .invalidURL }
        return try check(url)
    }

    /// `url` (without its fragment) and its host, if it is allowed.
    /// - Throws: ``PluginNetworkError`` naming why not.
    public func check(_ url: URL) throws(PluginNetworkError) -> (url: URL, host: PluginHost) {
        // URLComponents parses the same way URLSession will, so the host checked here is the host
        // the request goes to. Its percent-encoded host is used, so `%2e`-style tricks fail the
        // character check instead of being decoded into something else.
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { throw .invalidURL }
        let scheme = components.scheme?.lowercased() ?? ""
        guard scheme == "https" else { throw .insecureScheme(scheme) }
        guard components.percentEncodedUser == nil, components.percentEncodedPassword == nil else {
            throw .credentialsInURL
        }
        guard let rawHost = components.percentEncodedHost, !rawHost.isEmpty else { throw .invalidURL }
        guard let name = PluginHost.normalizedName(rawHost) else { throw .hostNotAllowed(rawHost) }
        let host = PluginHost(validatedName: name, port: components.port ?? PluginHost.defaultPort)
        guard hosts.contains(host) else { throw .hostNotAllowed(host.description) }
        components.fragment = nil
        guard let checked = components.url else { throw .invalidURL }
        return (checked, host)
    }
}

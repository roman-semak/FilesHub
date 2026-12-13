import Foundation
import Testing
@testable import Plugins

/// The allow-list (ADR 0019): HTTPS only, exact host and port, no credentials in URLs, no
/// IP-literal or localhost bypass.
struct NetworkPolicyTests {
    private let policy = PluginNetworkPolicy(hosts: Set([
        PluginHost("api.example.com"), PluginHost("files.example.com:8443"), PluginHost("127.0.0.1"),
    ].compactMap(\.self)))

    @Test(arguments: [
        "https://api.example.com/v1/list?path=%2F",
        "HTTPS://API.EXAMPLE.COM/x",
        "https://api.example.com:443/x",
        "https://files.example.com:8443/x",
        "https://127.0.0.1/x",
        "https://api.example.com/x#fragment",
    ])
    func allowsDeclaredHTTPSHosts(url: String) throws {
        let checked = try policy.check(url)
        #expect(checked.url.fragment == nil)
    }

    @Test(arguments: [
        ("http://api.example.com/x", PluginNetworkError.insecureScheme("http")),
        ("ftp://api.example.com/x", .insecureScheme("ftp")),
        ("file:///etc/passwd", .insecureScheme("file")),
        ("data:text/plain,hi", .insecureScheme("data")),
        ("https://evil.example/x", .hostNotAllowed("evil.example")),
        ("https://api.example.com.evil.example/x", .hostNotAllowed("api.example.com.evil.example")),
        ("https://api.example.com:8443/x", .hostNotAllowed("api.example.com:8443")),
        ("https://files.example.com/x", .hostNotAllowed("files.example.com")),
        ("https://user:pw@api.example.com/x", .credentialsInURL),
        ("https://api.example.com@evil.example/x", .credentialsInURL),
        ("https://localhost/x", .hostNotAllowed("localhost")),
        ("https://127.0.0.2/x", .hostNotAllowed("127.0.0.2")),
        ("https://[::1]/x", .hostNotAllowed("[::1]")),
        ("https://api.example.com./x", .hostNotAllowed("api.example.com.")),
        ("https://api%2eexample.com/x", .hostNotAllowed("api%2eexample.com")),
        ("not a url", .insecureScheme("")),
        ("/relative/path", .insecureScheme("")),
    ])
    func refusesEverythingElse(url: String, expected: PluginNetworkError) {
        #expect(throws: expected) { try policy.check(url) }
    }
}

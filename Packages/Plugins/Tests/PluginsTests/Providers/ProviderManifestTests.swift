import Foundation
import Testing
@testable import Plugins

/// The provider keys of `manifest.json`: hosts, secrets and file systems (ADR 0019).
struct ProviderManifestTests {
    private static func json(_ overrides: [String: Any?]) -> String {
        var object: [String: Any] = [
            "id": "p", "name": "P", "version": "1", "apiVersion": 1, "permissions": ["network"],
            "hosts": ["api.example.com", "Files.Example.com:8443"],
            "secrets": [["id": "token", "title": "Token", "hosts": ["api.example.com"]]],
            "providers": [["id": "fs", "title": "FS"]],
        ]
        for (key, value) in overrides {
            object[key] = value
        }
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    private func decode(_ json: String) throws(PluginManifestError) -> PluginManifest {
        try PluginManifest.decode(Data(json.utf8))
    }

    @Test func parsesAProviderPluginWithoutCommands() throws {
        let manifest = try decode(Self.json([:]))
        #expect(manifest.commands.isEmpty)
        #expect(manifest.providers.map(\.id) == ["fs"])
        #expect(manifest.hosts.map(\.description).sorted() == ["api.example.com", "files.example.com:8443"])
        #expect(manifest.secrets.first?.hosts.map(\.description) == ["api.example.com"])
        #expect(manifest.allows(.network))
    }

    @Test(arguments: [
        (json(["providers": [], "commands": nil]), PluginManifestError.noCommands),
        (json(["hosts": []]), .networkWithoutHosts),
        (json(["permissions": [], "secrets": []]), .hostsWithoutNetwork),
        (json(["hosts": ["*.example.com"]]), .invalidHost("*.example.com")),
        (json(["hosts": ["http://api.example.com"]]), .invalidHost("http://api.example.com")),
        (json(["hosts": ["api.example.com."]]), .invalidHost("api.example.com.")),
        (json(["hosts": ["[::1]"]]), .invalidHost("[::1]")),
        (json(["hosts": ["api.example.com:0"]]), .invalidHost("api.example.com:0")),
        (json(["hosts": ["user@api.example.com"]]), .invalidHost("user@api.example.com")),
        (
            json(["secrets": [["id": "t", "title": "T", "hosts": ["evil.example"]]]]),
            .secretHostNotListed(secret: "t", host: "evil.example")
        ),
        (json(["secrets": [["id": "t", "title": "T"]]]), .missingKey("secrets.t.hosts")),
        (json(["secrets": [["id": "t.x", "title": "T", "hosts": ["api.example.com"]]]]), .invalidSecretID("t.x")),
        (json(["providers": [["id": "a", "title": "A"], ["id": "a", "title": "B"]]]), .duplicateProviderID("a")),
        (json(["providers": [["id": "a/b", "title": "A"]]]), .invalidProviderID("a/b")),
        (json(["providers": [["id": "a"]]]), .missingKey("providers.a.title")),
    ])
    func rejectsInvalidProviderManifests(json: String, expected: PluginManifestError) {
        #expect(throws: expected) { try decode(json) }
    }

    @Test func hostEntriesParseStrictly() {
        #expect(PluginHost("API.Example.com")?.description == "api.example.com")
        #expect(PluginHost("api.example.com:443")?.description == "api.example.com")
        #expect(PluginHost("10.0.0.1:8443")?.port == 8443)
        #expect(PluginHost("localhost")?.name == "localhost")
        for bad in [
            "",
            ":443",
            "a..b",
            "-a.com",
            "a-.com",
            "a.com:",
            "a.com:08443",
            "a.com:65536",
            "a b.com",
            "ä.com",
        ] {
            #expect(PluginHost(bad) == nil, "\(bad) must be refused")
        }
    }
}

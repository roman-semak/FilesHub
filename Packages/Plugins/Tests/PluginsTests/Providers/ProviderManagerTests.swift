import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
@testable import Plugins

/// Enabling a provider plugin: host approval (again after an update), locations, secrets, stopping.
@MainActor
struct ProviderManagerTests {
    private let defaults: UserDefaults
    private let folder: TempPluginFolder
    private let api = FakeFilesAPI()
    private let store = InMemorySecretStore()

    init() throws {
        let suite = "ProviderManagerTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        folder = try TempPluginFolder()
        let example = ProviderFixture.exampleFolder
        let destination = folder.url.appending(path: "example-provider")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in ["manifest.json", "main.js"] {
            try FileManager.default.copyItem(at: example.appending(path: file), to: destination.appending(path: file))
        }
    }

    private func makeManager() -> PluginManager {
        PluginManager(
            directory: folder.directory, enablement: PluginEnablement(defaults: defaults),
            services: PluginServices(transport: api, secrets: store, limits: ProviderFixture.limits)
        )
    }

    private var hosts: [PluginHost] {
        [PluginHost("files.example.com")].compactMap(\.self)
    }

    @Test func enablingNeedsTheHostsApproved() async {
        let manager = makeManager()
        await manager.reload()
        #expect(manager.hostsNeedingApproval(for: "example-provider") == hosts)

        await manager.setEnabled(true, for: "example-provider")
        #expect(!manager.isEnabled("example-provider"), "not without approval")
        #expect(manager.locations.isEmpty)

        await manager.setEnabled(true, for: "example-provider", approvedHosts: hosts)
        #expect(manager.isEnabled("example-provider"))
        #expect(manager.hostsNeedingApproval(for: "example-provider") == nil)
        #expect(manager.locations.map(\.id) == ["example-provider/files"])
        #expect(manager.locations.first?.providerIdentifier == ProviderID("plugin:example-provider/files"))
    }

    @Test func changedHostsNeedApprovalAgain() async throws {
        let manager = makeManager()
        await manager.reload()
        await manager.setEnabled(true, for: "example-provider", approvedHosts: hosts)
        // An update adds a host.
        let manifestURL = folder.url.appending(path: "example-provider/manifest.json")
        let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
            .replacingOccurrences(
                of: #""hosts": ["files.example.com"]"#,
                with: #""hosts": ["files.example.com", "evil.example"]"#
            )
        try Data(manifest.utf8).write(to: manifestURL)
        await manager.reload()

        #expect(manager.isEnabled("example-provider"), "still on in the user's settings")
        #expect(manager.locations.isEmpty, "but it doesn't run")
        #expect(manager.errors["example-provider"] != nil)
        #expect(manager.hostsNeedingApproval(for: "example-provider")?.map(\.description) == [
            "evil.example",
            "files.example.com",
        ])
        // Approving a stale list isn't enough.
        await manager.setEnabled(true, for: "example-provider", approvedHosts: hosts)
        #expect(manager.locations.isEmpty)
    }

    @Test func openingALocationBrowsesItAndDisablingStopsIt() async throws {
        try await api.files.writeAll(VFSPath("/hello.txt"), data: Data("hi".utf8))
        let manager = makeManager()
        await manager.reload()
        await manager.setEnabled(true, for: "example-provider", approvedHosts: hosts)
        let location = try #require(manager.locations.first)

        // No token yet: opening fails with a clear error instead of an empty folder.
        await #expect(throws: VFSError.self) { try await manager.open(location) }
        #expect(await !manager.isSecretSet("token", of: "example-provider"))
        try await manager.setSecret(FakeFilesAPI.token, for: "token", of: "example-provider")
        #expect(await manager.isSecretSet("token", of: "example-provider"))

        let provider = try await manager.open(location)
        #expect(try await provider.listAll(.root).map(\.name) == ["hello.txt"])

        await manager.setEnabled(false, for: "example-provider")
        await #expect(throws: VFSError.self) { try await provider.listAll(.root) }
        #expect(manager.locations.isEmpty)

        try await manager.setSecret("", for: "token", of: "example-provider")
        #expect(await store.all.isEmpty, "an empty value removes the secret")
    }
}

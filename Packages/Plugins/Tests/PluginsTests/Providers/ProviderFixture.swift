import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
@testable import Plugins

/// Builds JavaScript file systems for tests: the example plugin from `docs/plugins` (read in place)
/// or an inline script, on a fake HTTP layer and an in-memory secret store.
enum ProviderFixture {
    static var exampleFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Providers
            .deletingLastPathComponent() // PluginsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Plugins
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo
            .appending(path: "docs/plugins/example-provider")
    }

    /// Small limits, so the tests exercise chunking and paging.
    static let limits = PluginLimits(
        callTimeout: .seconds(10), fetchTimeout: .seconds(5), maxResponseBytes: 1 << 20, maxRequestBytes: 1 << 20,
        readChunkSize: 64 * 1024, writeChunkSize: 32 * 1024, maxListItems: 5000, maxPageItems: 1000
    )

    /// The example plugin on `api`, with its token in the store (unless `token` is `nil`).
    static func example(
        api: FakeFilesAPI, token: String? = FakeFilesAPI.token, limits: PluginLimits = limits
    ) async throws -> (provider: JSFileSystemProvider, runtime: PluginRuntime) {
        let plugin = try PluginDirectory.load(exampleFolder)
        let store = InMemorySecretStore()
        let services = PluginServices(transport: api, secrets: store, limits: limits)
        if let token {
            try await services.vault(for: plugin.manifest)?.set(token, for: "token")
        }
        return try await provider(plugin: plugin, providerID: "files", services: services)
    }

    /// An inline provider plugin `sample` with file system `fs`.
    static func inline(
        _ script: String, hosts: [String] = ["api.test"], secrets: String = "[]",
        transport: any PluginHTTPTransport = NoNetworkTransport(), store: (any SecretStore)? = nil,
        limits: PluginLimits = limits, timeLimit: Duration = .milliseconds(500)
    ) async throws -> (provider: JSFileSystemProvider, runtime: PluginRuntime) {
        let hostList = hosts.map { "\"\($0)\"" }.joined(separator: ", ")
        let permissions = hosts.isEmpty ? "[]" : "[\"network\"]"
        let manifest = try PluginManifest.decode(Data("""
        {"id": "sample", "name": "Sample", "version": "1", "apiVersion": 1, "permissions": \(permissions),
         "hosts": [\(hostList)], "secrets": \(secrets), "providers": [{"id": "fs", "title": "Sample FS"}]}
        """.utf8))
        let plugin = PluginBundle(manifest: manifest, folder: URL(fileURLWithPath: "/tmp/sample"), script: script)
        let services = PluginServices(transport: transport, secrets: store, limits: limits)
        return try await provider(plugin: plugin, providerID: "fs", services: services, timeLimit: timeLimit)
    }

    private static func provider(
        plugin: PluginBundle, providerID: String, services: PluginServices, timeLimit: Duration = .seconds(2)
    ) async throws -> (provider: JSFileSystemProvider, runtime: PluginRuntime) {
        let runtime = try PluginRuntime(plugin: plugin, timeLimit: timeLimit, services: services)
        try await runtime.load()
        let capabilities = try #require(await runtime.capabilities(ofProvider: providerID))
        let provider = JSFileSystemProvider(
            runtime: runtime, providerID: providerID, capabilities: capabilities, limits: services.limits
        )
        return (provider, runtime)
    }
}

/// A transport answering every request with `handler` (and recording the requests).
final class ScriptedTransport: PluginHTTPTransport, @unchecked Sendable {
    // `@unchecked`: the only state is behind `lock`.
    private let lock = NSLock()
    private var sent: [PluginHTTPRequest] = []
    private let handler: @Sendable (PluginHTTPRequest) async throws -> PluginHTTPResponse

    init(_ handler: @escaping @Sendable (PluginHTTPRequest) async throws -> PluginHTTPResponse) {
        self.handler = handler
    }

    var requests: [PluginHTTPRequest] {
        lock.withLock { sent }
    }

    func send(_ request: PluginHTTPRequest, maxResponseBytes _: Int) async throws -> PluginHTTPResponse {
        lock.withLock { sent.append(request) }
        return try await handler(request)
    }
}

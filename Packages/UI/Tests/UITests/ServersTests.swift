import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// A connector that hands out in-memory "servers" and records what it was asked.
@MainActor
final class FakeServerConnector: ServerConnector {
    var providers: [ConnectionProfile.ID: InMemoryProvider] = [:]
    var failure: (any Error)?
    private(set) var opened: [ConnectionProfile.ID] = []
    private(set) var closed: [ConnectionProfile.ID] = []
    private(set) var tested: [ConnectionProfile.ID] = []

    func open(_ profile: ConnectionProfile) async throws -> (provider: any FileSystemProvider, startFolder: VFSPath) {
        opened.append(profile.id)
        if let failure {
            throw failure
        }
        let provider = providers[profile.id] ?? InMemoryProvider(id: profile.providerID)
        providers[profile.id] = provider
        try? await provider.makeDirectory(VFSPath("/home"))
        return try (provider, VFSPath("/home"))
    }

    func close(_ profileID: ConnectionProfile.ID) async {
        closed.append(profileID)
    }

    func test(_ profile: ConnectionProfile) async throws {
        tested.append(profile.id)
        if let failure {
            throw failure
        }
    }
}

struct UserCancelled: CancellableConnectionError {
    var isCancelledByUser: Bool {
        true
    }
}

struct LoginRefused: Error, LocalizedError {
    var errorDescription: String? {
        "The server rejected the login."
    }

    var failureReason: String? {
        "530 Login incorrect"
    }
}

@MainActor
struct ServersModelTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "dp-servers-\(UUID().uuidString)")

    private struct Fixture {
        let model: ServersModel
        let connector: FakeServerConnector
        let secrets: InMemorySecretStore
    }

    private func makeModel() -> Fixture {
        let connector = FakeServerConnector()
        let secrets = InMemorySecretStore()
        let store = ConnectionStore(fileURL: folder.appending(path: "connections.json"))
        return Fixture(
            model: ServersModel(store: store, secrets: secrets, connector: connector),
            connector: connector,
            secrets: secrets
        )
    }

    @Test func saveEditAndDelete() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = makeModel()
        let (model, connector, secrets) = (fixture.model, fixture.connector, fixture.secrets)
        var profile = ConnectionProfile(name: "Prod", kind: .sftp, host: "example.com")
        try await model.save(profile)
        #expect(model.profiles == [profile])
        #expect(connector.closed.isEmpty, "a new server has no connection to close")

        profile.port = 2222
        try await model.save(profile)
        #expect(model.profiles.first?.port == 2222)
        #expect(connector.closed == [profile.id], "an edited server reconnects with the new settings")

        try await secrets.setSecret("pw", for: SecretKey(profileID: profile.id, kind: .password))
        try await model.delete(profile)
        #expect(model.profiles.isEmpty)
        #expect(await secrets.all.isEmpty)

        let reloaded = makeModel().model
        await reloaded.load()
        #expect(reloaded.profiles.isEmpty)
    }

    @Test func openUsesTheProfilesStartFolder() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = makeModel().model
        let plain = ConnectionProfile(name: "a", kind: .ftp, host: "h")
        #expect(try await model.open(plain).folder == VFSPath("/home"))
        let withStart = ConnectionProfile(name: "b", kind: .ftp, host: "h", startPath: "/www")
        #expect(try await model.open(withStart).folder == VFSPath("/www"))
        #expect(model.connecting.isEmpty)
    }
}

@MainActor
struct AuthPromptCenterTests {
    private let profile = ConnectionProfile(name: "p", kind: .sftp, host: "h")

    @Test func questionsAreShownOneAtATimeInOrder() async throws {
        let center = AuthPromptCenter()
        async let password = center.password(for: profile, failedBefore: false)
        async let trust = center.trust(TrustRequest(
            profile: profile,
            algorithm: "ssh-ed25519",
            fingerprint: "SHA256:x",
            reason: .unknown
        ))
        try await waitFor { center.current != nil }
        let first = try #require(center.current)
        // Either may arrive first; answer whatever is on screen.
        answer(first, in: center)
        try await waitFor { center.current != nil && center.current?.id != first.id }
        let second = try #require(center.current)
        answer(second, in: center)
        #expect(await password == SecretAnswer(secret: "pw", remember: true))
        #expect(await trust == .acceptOnce)
        #expect(center.current == nil)
    }

    @Test func cancelReturnsNil() async throws {
        let center = AuthPromptCenter()
        async let passphrase = center.passphrase(forKeyAt: "/k", profile: profile, failedBefore: true)
        try await waitFor { center.current != nil }
        let question = try #require(center.current)
        guard case let .passphrase(path, failedBefore) = question.kind else {
            Issue.record("expected a passphrase question")
            return
        }
        #expect(path == "/k" && failedBefore)
        center.answer(question.id, secret: nil)
        #expect(await passphrase == nil)
    }

    private func answer(_ question: AuthPromptCenter.Question, in center: AuthPromptCenter) {
        switch question.kind {
        case .password: center.answer(question.id, secret: SecretAnswer(secret: "pw", remember: true))
        case .passphrase, .archivePassword: center.answer(question.id, secret: nil)
        case .trust: center.answer(question.id, trust: .acceptOnce)
        }
    }

    @Test func archivePasswordIsAskedWithoutAProfile() async throws {
        let center = AuthPromptCenter()
        async let password = center.archivePassword(for: "locked.zip", failedBefore: true)
        try await waitFor { center.current != nil }
        let question = try #require(center.current)
        guard case let .archivePassword(name, failedBefore) = question.kind else {
            Issue.record("expected an archive password question")
            return
        }
        #expect(name == "locked.zip" && failedBefore)
        #expect(question.profile == nil)
        center.answer(question.id, secret: SecretAnswer(secret: "pw", remember: false))
        #expect(await password == SecretAnswer(secret: "pw", remember: false))
        #expect(center.current == nil)
    }
}

@MainActor
struct WindowServersTests {
    private let local = InMemoryProvider(id: ProviderID("local"))
    private let folder = FileManager.default.temporaryDirectory.appending(path: "dp-winservers-\(UUID().uuidString)")

    private func makeWindow() async throws -> (DualPaneViewModel, FakeServerConnector) {
        try await local.makeDirectory(VFSPath("/Users"))
        let left = try PaneViewModel(provider: local, path: VFSPath("/Users"))
        var opened: [VFSPath] = []
        left.onOpenFile = { opened.append($0.path) }
        let window = try DualPaneViewModel(left: left, right: PaneViewModel(provider: local, path: VFSPath("/Users")))
        window.fileURLProvider = local
        let connector = FakeServerConnector()
        window.servers = ServersModel(
            store: ConnectionStore(fileURL: folder.appending(path: "c.json")), secrets: InMemorySecretStore(),
            connector: connector
        )
        window.start()
        return (window, connector)
    }

    @Test func connectingShowsTheServerInTheActiveTab() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (window, _) = try await makeWindow()
        let profile = ConnectionProfile(name: "Prod", kind: .sftp, host: "example.com", user: "roman")
        try await window.servers?.save(profile)
        await window.connect(to: profile)
        #expect(window.left.provider.id == profile.providerID)
        #expect(try window.left.path == VFSPath("/home"))
        #expect(window.left.locationName == "sftp://roman@example.com")
        #expect(window.activeServer == profile)
        #expect(window.right.provider.id == ProviderID("local"))

        // The sidebar's local places bring the tab back to the local disk, with local "open".
        try window.open(VFSPath("/Users"))
        #expect(window.left.provider.id == ProviderID("local"))
        #expect(window.left.onOpenFile != nil)
        #expect(window.left.locationName == nil)
    }

    @Test func failureShowsAnAlertButCancellationDoesNot() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (window, connector) = try await makeWindow()
        let profile = ConnectionProfile(name: "Prod", kind: .ftp, host: "h")
        connector.failure = UserCancelled()
        await window.connect(to: profile)
        #expect(window.connectionError == nil)
        #expect(window.left.provider.id == ProviderID("local"))

        connector.failure = LoginRefused()
        await window.connect(to: profile)
        #expect(window.connectionError?.message == "The server rejected the login.")
        #expect(window.connectionError?.detail == "530 Login incorrect")
        #expect(window.connectionError?.serverName == "Prod")
    }

    @Test func remoteFoldersAreNotAddedToRecents() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (window, _) = try await makeWindow()
        let profile = ConnectionProfile(name: "s", kind: .sftp, host: "h")
        await window.connect(to: profile)
        try await waitFor { !window.left.isLoading }
        #expect(try !window.sidebar.recents.contains(VFSPath("/home")))
    }
}

@MainActor
func waitFor(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("timed out")
            return
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}

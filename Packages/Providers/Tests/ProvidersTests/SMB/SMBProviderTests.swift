import Connections
import ConnectionsTestSupport
import Core
import Foundation
import os
import Testing
import VFS
import VFSContract
@testable import Providers

/// "Mounts" a share onto a temp folder and records what it was asked. No SMB server needed:
/// everything after the mount is the local file system, as on a real mount.
final class FakeMounter: SMBMounter {
    struct Call {
        let url: URL
        let user: String?
        let password: String?
    }

    struct State {
        var mounts: [Call] = []
        var unmounted: [SMBMount] = []
        var mounted = true
    }

    let point: URL
    let password: String?
    let alreadyMounted: Bool
    let failure: SMBMountError?
    let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(point: URL, password: String? = "secret", alreadyMounted: Bool = false, failure: SMBMountError? = nil) {
        self.point = point
        self.password = password
        self.alreadyMounted = alreadyMounted
        self.failure = failure
    }

    func mount(_ url: URL, user: String?, password: String?) async throws -> SMBMount {
        state.withLockUnchecked {
            $0.mounts.append(Call(url: url, user: user, password: password))
            $0.mounted = true
        }
        if let failure {
            throw failure
        }
        if let expected = self.password, user != nil, password != expected {
            throw SMBMountError.authenticationFailed
        }
        return SMBMount(point: point, ownedByUs: !alreadyMounted)
    }

    func unmount(_ mount: SMBMount) async {
        guard mount.ownedByUs else { return }
        state.withLockUnchecked {
            $0.unmounted.append(mount)
            $0.mounted = false
        }
    }

    func isMounted(_: SMBMount) -> Bool {
        state.withLockUnchecked { $0.mounted }
    }

    func eject() {
        state.withLockUnchecked { $0.mounted = false }
    }

    var mountCount: Int {
        state.withLockUnchecked { $0.mounts.count }
    }
}

struct SMBProviderTests {
    private let temp: TempDirectory
    private let profile = ConnectionProfile(name: "nas", kind: .smb, host: "nas.local", user: "roman", share: "Public")

    init() throws {
        temp = try TempDirectory()
    }

    private struct Fixture {
        let provider: SMBProvider
        let mounter: FakeMounter
        let secrets: InMemorySecretStore
    }

    private func make(
        mounter: FakeMounter? = nil, saved: String? = "secret", prompter: ScriptedPrompter = ScriptedPrompter()
    ) async throws -> Fixture {
        let mounter = mounter ?? FakeMounter(point: temp.url)
        let secrets = InMemorySecretStore()
        if let saved {
            try await secrets.setSecret(saved, for: SecretKey(profileID: profile.id, kind: .password))
        }
        let context = SMBConnectionContext(secrets: secrets, prompter: prompter, mounter: mounter)
        return Fixture(provider: SMBProvider(profile: profile, context: context), mounter: mounter, secrets: secrets)
    }

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        defer { temp.remove() }
        let fixture = try await make()
        let provider = fixture.provider
        try await provider.makeDirectory(VFSPath("/scratch"))
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: VFSPath("/scratch"))
        if case let .skipped(missing) = outcome {
            #expect(missing == [.trash], "only the Trash may be missing")
        }
    }

    @Test func pathsAreRelativeToTheShare() async throws {
        defer { temp.remove() }
        let fixture = try await make()
        let provider = fixture.provider
        let mounter = fixture.mounter
        try Data("x".utf8).write(to: temp.url.appending(path: "a.txt"))
        #expect(try await provider.listAll(.root).map(\.path) == [VFSPath("/a.txt")])
        #expect(try await provider.stat(VFSPath("/a.txt")).path == VFSPath("/a.txt"))
        // Errors name the share path, not /Volumes/…/private/var/…
        await #expect {
            _ = try await provider.stat(VFSPath("/missing"))
        } throws: { error in
            guard case let VFSError.notFound(path) = error else { return false }
            return path == (try? VFSPath("/missing"))
        }
        let url = try #require(mounter.state.withLockUnchecked { $0.mounts.first?.url })
        #expect(url.absoluteString == "smb://nas.local/Public")
    }

    @Test func shareNamesAreEncodedAndUserInfoIsLeftOut() {
        defer { temp.remove() }
        let odd = ConnectionProfile(
            name: "x", kind: .smb, host: "nas", port: 4445, user: "roman", share: "My Files #1"
        )
        let context = SMBConnectionContext(
            secrets: InMemorySecretStore(), prompter: ScriptedPrompter(), mounter: FakeMounter(point: temp.url)
        )
        #expect(SMBProvider(profile: odd, context: context).shareURL?
            .absoluteString == "smb://nas:4445/My%20Files%20%231")
    }

    @Test func disconnectUnmountsOnlyWhatItMounted() async throws {
        defer { temp.remove() }
        let oursFixture = try await make()
        let ours = oursFixture.provider
        let mounter = oursFixture.mounter
        _ = try await ours.connect()
        await ours.disconnect()
        #expect(mounter.state.withLockUnchecked { $0.unmounted.count } == 1)

        let sharedFixture = try await make(mounter: FakeMounter(point: temp.url, alreadyMounted: true))
        let shared = sharedFixture.provider
        let finderMount = sharedFixture.mounter
        _ = try await shared.connect()
        await shared.disconnect()
        #expect(finderMount.state.withLockUnchecked { $0.unmounted.isEmpty })
    }

    @Test func anEjectedShareIsMountedAgain() async throws {
        defer { temp.remove() }
        let fixture = try await make()
        let provider = fixture.provider
        let mounter = fixture.mounter
        _ = try await provider.listAll(.root)
        mounter.eject()
        _ = try await provider.listAll(.root)
        #expect(mounter.mountCount == 2)
    }

    @Test func missingPasswordIsAskedThenWrongOneAskedAgain() async throws {
        defer { temp.remove() }
        let prompter = ScriptedPrompter(passwords: [
            SecretAnswer(secret: "wrong", remember: true),
            SecretAnswer(secret: "secret", remember: true),
        ])
        let fixture = try await make(saved: nil, prompter: prompter)
        let provider = fixture.provider
        let mounter = fixture.mounter
        let secrets = fixture.secrets
        _ = try await provider.connect()
        #expect(await prompter.asked == [.password(failedBefore: false), .password(failedBefore: true)])
        #expect(mounter.state.withLockUnchecked { $0.mounts.map(\.password) } == ["wrong", "secret"])
        #expect(try await secrets.secret(for: SecretKey(profileID: profile.id, kind: .password)) == "secret")
    }

    @Test func cancelledPromptAndServerErrors() async throws {
        defer { temp.remove() }
        let cancelledFixture = try await make(saved: nil)
        let cancelled = cancelledFixture.provider
        await #expect(throws: RemoteError.cancelledByUser) { _ = try await cancelled.connect() }

        let missingShareFixture = try await make(mounter: FakeMounter(point: temp.url, failure: .noSuchShare))
        let missingShare = missingShareFixture.provider
        await #expect(throws: RemoteError.self) { _ = try await missingShare.connect() }
    }

    @Test func netFSStatusesAndShareMatching() throws {
        #expect(NetFSMounter.error(EAUTH) == .authenticationFailed)
        #expect(NetFSMounter.error(ETIMEDOUT) == .unreachable)
        #expect(NetFSMounter.error(-5998) == .noSuchShare)
        #expect(NetFSMounter.error(12345) == .failed(12345))
        let mounted = try #require(URL(string: "smb://roman@NAS.local/public"))
        let wanted = try #require(URL(string: "smb://nas.local/Public"))
        #expect(NetFSMounter.sameShare(mounted, wanted))
        #expect(try !NetFSMounter.sameShare(mounted, #require(URL(string: "smb://nas.local/Other"))))
    }
}

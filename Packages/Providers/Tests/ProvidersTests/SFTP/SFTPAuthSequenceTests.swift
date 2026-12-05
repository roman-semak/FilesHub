import Connections
import ConnectionsTestSupport
import Foundation
import NIOSSH
import Testing
@testable import Providers

struct SFTPAuthSequenceTests {
    private let profile = ConnectionProfile(name: "p", kind: .sftp, host: "h")

    private func passwordOf(_ offer: UncheckedBox<NIOSSHUserAuthenticationOffer>?) -> String? {
        guard case let .password(password)? = offer?.value.offer else { return nil }
        return password.password
    }

    private func isKey(_ offer: UncheckedBox<NIOSSHUserAuthenticationOffer>?) -> Bool {
        guard case .privateKey? = offer?.value.offer else { return false }
        return true
    }

    @Test func savedPasswordFirstThenPromptSaysItFailed() async {
        let secrets = InMemorySecretStore([SecretKey(profileID: profile.id, kind: .password): "saved"])
        let prompter = ScriptedPrompter(passwords: [SecretAnswer(secret: "typed", remember: true)])
        let sequence = SFTPAuthSequence(
            profile: profile,
            user: "u",
            steps: [.password],
            secrets: secrets,
            prompter: prompter
        )
        #expect(await passwordOf(sequence.next(allowsPublicKey: true, allowsPassword: true)) == "saved")
        #expect(await passwordOf(sequence.next(allowsPublicKey: true, allowsPassword: true)) == "typed")
        #expect(await prompter.asked == [.password(failedBefore: true)])
        #expect(await sequence.pendingSaves == [SecretKey(profileID: profile.id, kind: .password): "typed"])
    }

    @Test func givesUpAfterThreePrompts() async {
        let answers = (1 ... 5).map { SecretAnswer(secret: "p\($0)", remember: false) }
        let prompter = ScriptedPrompter(passwords: answers)
        let sequence = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.password], secrets: InMemorySecretStore(), prompter: prompter
        )
        var offered: [String?] = []
        for _ in 0 ..< 4 {
            await offered.append(passwordOf(sequence.next(allowsPublicKey: true, allowsPassword: true)))
        }
        #expect(offered == ["p1", "p2", "p3", nil])
        #expect(await prompter.asked == [
            .password(failedBefore: false),
            .password(failedBefore: true),
            .password(failedBefore: true),
        ])
        #expect(await sequence.pendingSaves.isEmpty)
        #expect(await !sequence.cancelled)
    }

    @Test func cancellingThePromptStops() async {
        let sequence = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.password], secrets: InMemorySecretStore(),
            prompter: ScriptedPrompter()
        )
        #expect(await sequence.next(allowsPublicKey: true, allowsPassword: true) == nil)
        #expect(await sequence.cancelled)
    }

    @Test func rememberingOnlyTheLastTypedPassword() async {
        let prompter = ScriptedPrompter(passwords: [
            SecretAnswer(secret: "wrong", remember: true), SecretAnswer(secret: "right", remember: false),
        ])
        let sequence = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.password], secrets: InMemorySecretStore(), prompter: prompter
        )
        _ = await sequence.next(allowsPublicKey: true, allowsPassword: true)
        _ = await sequence.next(allowsPublicKey: true, allowsPassword: true)
        #expect(await sequence.pendingSaves.isEmpty)
    }

    @Test func keysThenPasswordAndServerMethodsAreRespected() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let key = try KeyGen.make("ed25519", in: temp.url)
        let prompter = ScriptedPrompter(passwords: [SecretAnswer(secret: "pw", remember: false)])
        let sequence = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.key(path: key, explicit: false), .password],
            secrets: InMemorySecretStore(), prompter: prompter
        )
        #expect(await isKey(sequence.next(allowsPublicKey: true, allowsPassword: true)))
        #expect(await passwordOf(sequence.next(allowsPublicKey: true, allowsPassword: true)) == "pw")

        let keyOnly = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.key(path: key, explicit: false), .password],
            secrets: InMemorySecretStore(), prompter: ScriptedPrompter()
        )
        #expect(await keyOnly.next(allowsPublicKey: false, allowsPassword: false) == nil)
        #expect(await !keyOnly.cancelled)
    }

    @Test func encryptedExplicitKeyUsesSavedPassphraseOrAsksAgain() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let key = try KeyGen.make("ed25519", passphrase: "secret", in: temp.url)
        let passphraseKey = SecretKey(profileID: profile.id, kind: .passphrase)

        let saved = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.key(path: key, explicit: true)],
            secrets: InMemorySecretStore([passphraseKey: "secret"]), prompter: ScriptedPrompter()
        )
        #expect(await isKey(saved.next(allowsPublicKey: true, allowsPassword: true)))

        let prompter = ScriptedPrompter(passphrases: [
            SecretAnswer(secret: "nope", remember: true), SecretAnswer(secret: "secret", remember: true),
        ])
        let asked = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.key(path: key, explicit: true)],
            secrets: InMemorySecretStore([passphraseKey: "stale"]), prompter: prompter
        )
        #expect(await isKey(asked.next(allowsPublicKey: true, allowsPassword: true)))
        #expect(await prompter.asked == [
            .passphrase(path: key, failedBefore: false), .passphrase(path: key, failedBefore: true),
        ])
        #expect(await asked.pendingSaves == [passphraseKey: "secret"])
    }

    @Test func unusableExplicitKeyIsReported() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let ecdsa = try KeyGen.make("ecdsa", in: temp.url)
        let sequence = SFTPAuthSequence(
            profile: profile, user: "u", steps: [.key(path: ecdsa, explicit: true)],
            secrets: InMemorySecretStore(), prompter: ScriptedPrompter()
        )
        #expect(await sequence.next(allowsPublicKey: true, allowsPassword: true) == nil)
        #expect(await sequence.keyError != nil)
    }
}

import Connections
import ConnectionsTestSupport
import Testing

struct ScriptedPrompterTests {
    @Test func answersInOrderThenGivesUp() async {
        let profile = ConnectionProfile(name: "p", kind: .sftp, host: "h")
        let prompter = ScriptedPrompter(passwords: [SecretAnswer(secret: "a", remember: true)], trust: [.acceptOnce])
        #expect(await prompter.password(for: profile, failedBefore: false)?.secret == "a")
        #expect(await prompter.password(for: profile, failedBefore: true) == nil)
        let request = TrustRequest(
            profile: profile,
            algorithm: "ssh-ed25519",
            fingerprint: "SHA256:x",
            reason: .unknown
        )
        #expect(await prompter.trust(request) == .acceptOnce)
        #expect(await prompter.trust(request) == .reject)
        #expect(await prompter.asked.count == 4)
    }
}

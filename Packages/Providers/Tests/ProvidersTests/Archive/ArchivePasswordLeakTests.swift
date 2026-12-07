import Connections
import ConnectionsTestSupport
import Core
import Foundation
import OSLog
import Testing
import VFS
@testable import Providers

/// The password must never show up in errors, descriptions or the log.
struct ArchivePasswordLeakTests {
    static let password = "leak-canary-7Q2x"

    @Test
    func passwordObjectNeverDescribesItself() {
        let password = ArchivePassword(Self.password)
        for text in [String(describing: password), String(reflecting: password), "\(password)"] {
            #expect(!text.contains(Self.password))
        }
        password.withCString { #expect(String(cString: $0) == Self.password) }
    }

    @Test
    func errorsNeverContainThePassword() {
        let errors: [ArchiveError] = [
            .encrypted(name: "a.zip"), .wrongPassword(name: "a.zip"), .unsupportedEncryption(name: "a.7z"),
            ArchiveReader.classify("Incorrect passphrase", name: "a.zip", hasPassword: true, inEncryptedEntry: true),
        ]
        for error in errors {
            #expect(!(error.errorDescription ?? "").contains(Self.password))
            #expect(!String(reflecting: error).contains(Self.password))
        }
    }

    @Test
    func libarchiveMessagesAreClassified() {
        let classify = { (reason: String, hasPassword: Bool, encrypted: Bool) in
            ArchiveReader.classify(reason, name: "x.zip", hasPassword: hasPassword, inEncryptedEntry: encrypted)
        }
        #expect(classify("Passphrase required for this entry", false, true) == .encrypted(name: "x.zip"))
        #expect(classify("Incorrect passphrase", true, true) == .wrongPassword(name: "x.zip"))
        #expect(classify("ZIP bad CRC", true, true) == .wrongPassword(name: "x.zip"))
        #expect(classify("ZIP bad CRC", true, false) == .unreadable(name: "x.zip", reason: "ZIP bad CRC"))
        #expect(
            classify("The archive header is encrypted, but currently not supported", false, false)
                == .unsupportedEncryption(name: "x.zip")
        )
    }

    @Test(.enabled(if: EncryptedArchiveFixtures.toolsAvailable))
    func logNeverContainsThePassword() async throws {
        let start = Date()
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try EncryptedArchiveFixtures.makeZip(.aes256, password: Self.password, in: temp.url)
        let local = LocalProvider()
        let prompter = ScriptedPrompter(archivePasswords: [
            SecretAnswer(secret: "wrong-\(Self.password)", remember: false),
            SecretAnswer(secret: Self.password, remember: true),
        ])
        let store = InMemorySecretStore()
        let service = LibArchiveService(localProviderID: local.id, passwordPrompter: prompter, passwordStore: store)
        _ = try await service.open(local.stat(VFSPath(url.path)), in: local)

        let log = try OSLogStore(scope: .currentProcessIdentifier)
        let messages = try log.getEntries(at: log.position(date: start))
            .compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == "app.dualpane" }
            .map(\.composedMessage)
        #expect(messages.contains { $0.contains("Unlocked an archive") }, "the unlock was logged")
        #expect(!messages.contains { $0.contains(Self.password) })
    }
}

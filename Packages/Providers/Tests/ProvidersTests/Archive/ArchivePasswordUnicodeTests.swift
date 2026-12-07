import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
@testable import Providers

/// Non-ASCII passwords: the zip's bytes are NFC or NFD, the typed text may be the other one.
@Suite(.enabled(if: EncryptedArchiveFixtures.Method.zipCrypto.isAvailable, "needs /usr/bin/zip"))
struct ArchivePasswordUnicodeTests {
    /// "pw-äїx" built from explicit scalars, so the source file's own normalization can't matter.
    static let composed = "pw-\u{00E4}\u{0457}x"
    static let decomposed = "pw-a\u{0308}\u{0456}\u{0308}x"
    static let composedBytes: [UInt8] = [0x70, 0x77, 0x2D, 0xC3, 0xA4, 0xD1, 0x97, 0x78]
    static let decomposedBytes: [UInt8] = [0x70, 0x77, 0x2D, 0x61, 0xCC, 0x88, 0xD1, 0x96, 0xCC, 0x88, 0x78]

    @Test
    func theTestStringsHaveTheExpectedBytes() {
        #expect(Array(Self.composed.utf8) == Self.composedBytes)
        #expect(Array(Self.decomposed.utf8) == Self.decomposedBytes)
        #expect(Self.composed == Self.decomposed, "Swift treats them as equal; the archive does not")
    }

    @Test
    func formsAreAsGivenThenNFCThenNFDWithoutDuplicates() {
        #expect(ArchivePassword.forms(of: "plain").count == 1)
        let fromComposed = ArchivePassword.forms(of: Self.composed).map { Array($0.utf8) }
        #expect(fromComposed == [Self.composedBytes, Self.decomposedBytes])
        let fromDecomposed = ArchivePassword.forms(of: Self.decomposed).map { Array($0.utf8) }
        #expect(fromDecomposed == [Self.decomposedBytes, Self.composedBytes])
    }

    /// The archive was made with `archiveBytes`; the user types `typed`.
    struct Case {
        let archiveBytes: [UInt8]
        let typed: String
    }

    static let cases = [
        Case(archiveBytes: decomposedBytes, typed: composed),
        Case(archiveBytes: composedBytes, typed: decomposed),
        Case(archiveBytes: composedBytes, typed: composed),
        Case(archiveBytes: decomposedBytes, typed: decomposed),
    ]

    @Test(arguments: cases)
    func opensWhicheverFormTheArchiveUses(_ testCase: Case) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try EncryptedArchiveFixtures.makeZip(passwordBytes: testCase.archiveBytes, in: temp.url)
        let local = LocalProvider()
        let item = try await local.stat(VFSPath(url.path))
        let prompter = ScriptedPrompter(archivePasswords: [SecretAnswer(secret: testCase.typed, remember: true)])
        let store = InMemorySecretStore()
        let service = LibArchiveService(localProviderID: local.id, passwordPrompter: prompter, passwordStore: store)

        let provider = try await service.open(item, in: local)
        #expect(try await provider.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(try await provider.readAll(VFSPath("/docs/plan.md")) == Data("# Plan".utf8))
        #expect(await prompter.asked.count == 1, "the other form is tried without asking again")
        // What is remembered is the form that worked, byte for byte.
        let saved = try #require(await store.all.values.first)
        #expect(Array(saved.utf8) == testCase.archiveBytes)

        // The next open uses the remembered bytes and doesn't ask.
        let second = ScriptedPrompter()
        let again = LibArchiveService(localProviderID: local.id, passwordPrompter: second, passwordStore: store)
        let reopened = try await again.open(item, in: local)
        #expect(try await reopened.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(await second.asked.isEmpty)
    }

    @Test
    func aDifferentPasswordIsStillWrong() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try EncryptedArchiveFixtures.makeZip(passwordBytes: Self.decomposedBytes, in: temp.url)
        let local = LocalProvider()
        let item = try await local.stat(VFSPath(url.path))
        let wrong = SecretAnswer(secret: "pw-\u{00E4}\u{0457}y", remember: true)
        let prompter = ScriptedPrompter(archivePasswords: Array(repeating: wrong, count: 3))
        let store = InMemorySecretStore()
        let service = LibArchiveService(localProviderID: local.id, passwordPrompter: prompter, passwordStore: store)
        do {
            _ = try await service.open(item, in: local)
            Issue.record("a wrong password must not open the archive")
        } catch let VFSError.underlying(_, error) {
            #expect(error as? ArchiveError == .wrongPassword(name: "locked.zip"))
        }
        #expect(await store.all.isEmpty)
    }
}

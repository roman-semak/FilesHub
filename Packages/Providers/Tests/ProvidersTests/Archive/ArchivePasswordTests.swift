import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
import VFS
@testable import Providers

/// Opening password-protected archives: prompting, retries, cancel, remembered passwords.
@Suite(.enabled(if: EncryptedArchiveFixtures.toolsAvailable, "needs /usr/bin/zip and /usr/bin/bsdtar"))
struct ArchivePasswordTests {
    /// ASCII on purpose: a non-ASCII password reached `zip` in another Unicode normalization than
    /// the Swift literal (NFD vs NFC), so the bytes differed. See the notes in the M7 plan.
    static let password = "s3cret-Password"

    /// A local disk, a service using `prompter` and `store`, and the encrypted archive's item.
    struct Fixture {
        let temp: TempDirectory
        let local = LocalProvider()
        let item: FileItem
        let service: LibArchiveService

        init(
            _ method: EncryptedArchiveFixtures.Method,
            prompter: ScriptedPrompter?,
            store: InMemorySecretStore? = nil
        ) async throws {
            temp = try TempDirectory()
            let url = try EncryptedArchiveFixtures.makeZip(
                method,
                password: ArchivePasswordTests.password,
                in: temp.url
            )
            item = try await local.stat(VFSPath(url.path))
            service = LibArchiveService(localProviderID: local.id, passwordPrompter: prompter, passwordStore: store)
        }

        func open() async throws -> any FileSystemProvider {
            try await service.open(item, in: local)
        }
    }

    static func answer(_ secret: String, remember: Bool = false) -> SecretAnswer {
        SecretAnswer(secret: secret, remember: remember)
    }

    @Test(arguments: EncryptedArchiveFixtures.Method.allCases)
    func correctPasswordListsAndReads(_ method: EncryptedArchiveFixtures.Method) async throws {
        let prompter = ScriptedPrompter(archivePasswords: [Self.answer(Self.password)])
        let store = InMemorySecretStore()
        let fixture = try await Fixture(method, prompter: prompter, store: store)
        defer { fixture.temp.remove() }
        let provider = try await fixture.open()
        #expect(try await provider.listAll(.root).map(\.name).sorted() == ["docs", "secret.txt"])
        #expect(try await provider.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(try await provider.readAll(VFSPath("/docs/plan.md")) == Data("# Plan".utf8))
        #expect(try await provider.readAll(VFSPath("/secret.txt"), range: 4 ..< 10) == Data("secret".utf8))
        #expect(await prompter.asked == [.archivePassword(name: "locked.zip", failedBefore: false)])
        #expect(await store.all.isEmpty, "not remembered unless asked")
    }

    @Test(arguments: EncryptedArchiveFixtures.Method.allCases)
    func wrongPasswordIsAskedAgain(_ method: EncryptedArchiveFixtures.Method) async throws {
        let prompter = ScriptedPrompter(archivePasswords: [Self.answer("nope"), Self.answer(Self.password)])
        let fixture = try await Fixture(method, prompter: prompter)
        defer { fixture.temp.remove() }
        let provider = try await fixture.open()
        #expect(try await provider.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(await prompter.asked == [
            .archivePassword(name: "locked.zip", failedBefore: false),
            .archivePassword(name: "locked.zip", failedBefore: true),
        ])
    }

    @Test
    func givesUpAfterThreeWrongPasswords() async throws {
        let prompter = ScriptedPrompter(archivePasswords: Array(repeating: Self.answer("nope"), count: 5))
        let fixture = try await Fixture(.aes256, prompter: prompter)
        defer { fixture.temp.remove() }
        do {
            _ = try await fixture.open()
            Issue.record("a wrong password must not open the archive")
        } catch let VFSError.underlying(_, error) {
            #expect(error as? ArchiveError == .wrongPassword(name: "locked.zip"))
        }
        #expect(await prompter.asked.count == 3)
    }

    @Test
    func cancelEndsCleanlyAndLeavesNoTempFile() async throws {
        let prompter = ScriptedPrompter(archivePasswords: [nil])
        let fixture = try await Fixture(.zipCrypto, prompter: prompter)
        defer { fixture.temp.remove() }
        // Opened from "a server", so the archive is spooled to a temp file first.
        let remote = LocalProvider(id: ProviderID("remote"))
        let spool = fixture.temp.url.appendingPathComponent("spool")
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: false)
        let service = LibArchiveService(localProviderID: nil, spoolDirectory: spool, passwordPrompter: prompter)
        await #expect(throws: CancellationError.self) { _ = try await service.open(fixture.item, in: remote) }
        #expect(await prompter.asked.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: spool.path).isEmpty)
    }

    @Test
    func rememberedPasswordIsUsedWithoutAsking() async throws {
        let store = InMemorySecretStore()
        let first = ScriptedPrompter(archivePasswords: [Self.answer(Self.password, remember: true)])
        let fixture = try await Fixture(.aes256, prompter: first, store: store)
        defer { fixture.temp.remove() }
        _ = try await fixture.open()
        let saved = await store.all
        #expect(saved.count == 1)
        let key = try #require(saved.keys.first)
        #expect(key.kind == .archivePassword)
        #expect(!key.account.contains(Self.password))
        #expect(key == ArchiveIdentity.secretKey(provider: fixture.local.id, item: fixture.item))

        let second = ScriptedPrompter()
        let again = LibArchiveService(localProviderID: fixture.local.id, passwordPrompter: second, passwordStore: store)
        let provider = try await again.open(fixture.item, in: fixture.local)
        #expect(try await provider.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(await second.asked.isEmpty)
    }

    @Test
    func staleRememberedPasswordIsForgottenAndUserIsAsked() async throws {
        let store = InMemorySecretStore()
        let prompter = ScriptedPrompter(archivePasswords: [Self.answer(Self.password)])
        let fixture = try await Fixture(.zipCrypto, prompter: prompter, store: store)
        defer { fixture.temp.remove() }
        let key = try #require(ArchiveIdentity.secretKey(provider: fixture.local.id, item: fixture.item))
        try await store.setSecret("old password", for: key)
        let provider = try await fixture.open()
        #expect(try await provider.readAll(VFSPath("/secret.txt")) == Data("top secret".utf8))
        #expect(await prompter.asked == [.archivePassword(name: "locked.zip", failedBefore: false)])
        #expect(await store.all.isEmpty)
    }

    @Test
    func withoutPrompterEntriesAreListedButLocked() async throws {
        let fixture = try await Fixture(.zipCrypto, prompter: nil)
        defer { fixture.temp.remove() }
        let provider = try await fixture.open()
        #expect(try await provider.listAll(.root).count == 2)
        do {
            _ = try await provider.readAll(VFSPath("/secret.txt"))
            Issue.record("reading without a password must fail")
        } catch let VFSError.underlying(_, error) {
            #expect(error as? ArchiveError == .encrypted(name: "secret.txt"))
        }
    }

    @Test
    func sevenZipWithEncryptedHeaderFailsClearlyWithoutAsking() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("names.7z")
        try EncryptedArchiveFixtures.sevenZipWithEncryptedHeader().write(to: url)
        let local = LocalProvider()
        let prompter = ScriptedPrompter(archivePasswords: [Self.answer(Self.password)])
        let service = LibArchiveService(localProviderID: local.id, passwordPrompter: prompter)
        let item = try await local.stat(VFSPath(url.path))
        do {
            _ = try await service.open(item, in: local)
            Issue.record("libarchive can't decrypt 7z")
        } catch let VFSError.underlying(_, error) {
            #expect(error as? ArchiveError == .unsupportedEncryption(name: "names.7z"))
        }
        #expect(await prompter.asked.isEmpty, "no point asking for a password that can't be used")
    }

    @Test
    func identityChangesWithTheArchive() throws {
        let path = try VFSPath("/a/b.zip")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let item = FileItem(path: path, kind: .file, size: 10, modified: date)
        let key = ArchiveIdentity.secretKey(provider: ProviderID("local"), item: item)
        #expect(key != nil)
        #expect(key == ArchiveIdentity.secretKey(provider: ProviderID("local"), item: item))
        let touched = FileItem(path: path, kind: .file, size: 10, modified: date.addingTimeInterval(5))
        #expect(key != ArchiveIdentity.secretKey(provider: ProviderID("local"), item: touched))
        #expect(key != ArchiveIdentity.secretKey(provider: ProviderID("sftp"), item: item))
        #expect(ArchiveIdentity
            .secretKey(provider: ProviderID("local"), item: FileItem(path: path, kind: .file)) == nil)
    }
}

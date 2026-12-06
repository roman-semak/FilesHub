import Core
import Foundation
@testable import Providers
import Testing
import VFS
import VFSContract

/// The archive provider over fixtures made in temp folders.
struct ArchiveProviderTests {
    /// A tree with nested folders, Unicode names and a folder the contract suite uses as scratch.
    static let tree: [String: String] = [
        "scratch/": "",
        "readme.txt": "hello archive",
        "docs/guide.md": "# Guide",
        "docs/deep/nested/leaf.txt": "leaf",
        "Папка/файл ü.txt": "юнікод",
        "emoji 🎉.txt": "party",
    ]

    enum Kind: String, CaseIterable, Sendable {
        case zip, tarGz, tar, tarBz2, tarXz, sevenZip

        var fileName: String {
            switch self {
            case .zip: "fixture.zip"
            case .tarGz: "fixture.tar.gz"
            case .tar: "fixture.tar"
            case .tarBz2: "fixture.tar.bz2"
            case .tarXz: "fixture.tar.xz"
            case .sevenZip: "fixture.7z"
            }
        }

        func make(output: URL, source: URL) throws {
            switch self {
            case .zip: try ArchiveFixtures.zip(output: output, source: source)
            case .tarGz: try ArchiveFixtures.tar(["-czf"], output: output, source: source)
            case .tar: try ArchiveFixtures.tar(["-cf"], output: output, source: source)
            case .tarBz2: try ArchiveFixtures.tar(["-cjf"], output: output, source: source)
            case .tarXz: try ArchiveFixtures.tar(["-cJf"], output: output, source: source)
            case .sevenZip: try ArchiveFixtures.tar(["--format", "7zip", "-cf"], output: output, source: source)
            }
        }
    }

    static func makeArchive(_ kind: Kind, in temp: TempDirectory) throws -> URL {
        let source = temp.url.appendingPathComponent("source")
        try ArchiveFixtures.makeTree(tree, in: source)
        let output = temp.url.appendingPathComponent(kind.fileName)
        try kind.make(output: output, source: source)
        return output
    }

    @Test(arguments: [Kind.zip, .tarGz], ProviderContract.Case.allCases)
    func contract(_ kind: Kind, _ testCase: ProviderContract.Case) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let provider = try await ArchiveProvider.open(url: Self.makeArchive(kind, in: temp))
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: VFSPath("/scratch"))
        if !testCase.requiredCapabilities.subtracting(provider.capabilities).isEmpty {
            #expect(outcome != .passed, "write cases are skipped on a read-only archive")
        }
    }

    @Test(arguments: Kind.allCases)
    func listsNestedFoldersAndUnicodeNamesAndReadsContent(_ kind: Kind) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let provider = try await ArchiveProvider.open(url: Self.makeArchive(kind, in: temp))
        let top = try await provider.listAll(.root).map(\.name).map(Self.nfc).sorted()
        #expect(top == ["docs", "emoji 🎉.txt", "readme.txt", "scratch", "Папка"].map(Self.nfc).sorted())
        let leaf = try VFSPath("/docs/deep/nested/leaf.txt")
        #expect(try await provider.readAll(leaf) == Data("leaf".utf8))
        #expect(try await provider.stat(leaf).size == 4)
        #expect(try await provider.stat(VFSPath("/docs/deep")).kind == .directory)
        // The Unicode file is found by its listed name, whatever normalization the tool stored.
        let folder = try await provider.listAll(.root).first { Self.nfc($0.name) == Self.nfc("Папка") }
        let inner = try await provider.listAll(#require(folder).path)
        #expect(inner.map { Self.nfc($0.name) } == [Self.nfc("файл ü.txt")])
        #expect(try await provider.readAll(#require(inner.first).path) == Data("юнікод".utf8))
    }

    @Test
    func readsByteRangesAndRepeatsFromCache() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let payload = (0 ..< 300_000).map { String($0 % 10) }.joined()
        let source = temp.url.appendingPathComponent("src")
        try ArchiveFixtures.makeTree(["big.txt": payload, "small.txt": "small"], in: source)
        let output = temp.url.appendingPathComponent("r.tar.gz")
        try ArchiveFixtures.tar(["-czf"], output: output, source: source)
        let provider = try await ArchiveProvider.open(url: output)
        let big = try VFSPath("/big.txt")
        let slice = try await provider.readAll(big, range: 123_456 ..< 200_000)
        #expect(slice == Data(payload.utf8)[123_456 ..< 200_000])
        #expect(try await provider.readAll(big) == Data(payload.utf8))
        let small = try VFSPath("/small.txt")
        #expect(try await provider.readAll(small) == Data("small".utf8))
        #expect(try await provider.readAll(small, range: 1 ..< 3) == Data("ma".utf8))
    }

    @Test
    func addsImplicitFoldersForEntriesWithoutFolderEntries() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("flat.zip")
        try ArchiveFixtures.rawZip([
            (Array("a/b/c.txt".utf8), Data("c".utf8)),
            (Array("a/top.txt".utf8), Data("t".utf8)),
        ]).write(to: url)
        let provider = try await ArchiveProvider.open(url: url)
        #expect(try await provider.listAll(.root).map(\.name) == ["a"])
        #expect(try await provider.listAll(VFSPath("/a")).map(\.name).sorted() == ["b", "top.txt"])
        #expect(try await provider.stat(VFSPath("/a/b")).kind == .directory)
        #expect(try await provider.readAll(VFSPath("/a/b/c.txt")) == Data("c".utf8))
    }

    @Test
    func rejectsPathTraversalAndAbsoluteEntries() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("evil.zip")
        try ArchiveFixtures.rawZip([
            (Array("../evil.txt".utf8), Data("x".utf8)),
            (Array("/etc/abs.txt".utf8), Data("x".utf8)),
            (Array("ok/../../escape.txt".utf8), Data("x".utf8)),
            (Array("good.txt".utf8), Data("g".utf8)),
        ]).write(to: url)
        let provider = try await ArchiveProvider.open(url: url)
        #expect(try await provider.listAll(.root).map(\.name) == ["good.txt"])
        #expect(provider.rejectedEntryNames.count == 3)
        await #expect(throws: VFSError.self) { _ = try await provider.stat(VFSPath("/evil.txt")) }
        await #expect(throws: VFSError.self) { _ = try await provider.stat(VFSPath("/etc/abs.txt")) }
    }

    @Test
    func decodesLegacyCodePageNames() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("dos.zip")
        let cp866 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosRussian.rawValue)
        ))
        // CP866 is Russian DOS: it has no Ukrainian "і", so the fixture name avoids it.
        let name = try #require("Привет.txt".data(using: cp866))
        try ArchiveFixtures.rawZip([(Array(name), Data("hi".utf8))]).write(to: url)
        let cyrillic = try await ArchiveProvider.open(.local(url, displayName: "dos.zip"), legacy: .cp866)
        #expect(try await cyrillic.listAll(.root).map(\.name) == ["Привет.txt"])
        #expect(try await cyrillic.readAll(VFSPath("/Привет.txt")) == Data("hi".utf8))
        let western = try await ArchiveProvider.open(.local(url, displayName: "dos.zip"), legacy: .cp437)
        #expect(try await western.listAll(.root).count == 1, "any code page still gives a usable name")
    }

    @Test
    func encryptedEntryFailsWithClearError() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = temp.url.appendingPathComponent("src")
        try ArchiveFixtures.makeTree(["secret.txt": "top secret"], in: source)
        let url = temp.url.appendingPathComponent("locked.zip")
        try ArchiveFixtures.zip(output: url, source: source, password: "pw")
        let provider = try await ArchiveProvider.open(url: url)
        #expect(try await provider.listAll(.root).map(\.name) == ["secret.txt"])
        do {
            _ = try await provider.readAll(VFSPath("/secret.txt"))
            Issue.record("reading an encrypted entry must fail")
        } catch let VFSError.underlying(_, error) {
            #expect(error as? ArchiveError == .encrypted(name: "secret.txt"))
        }
    }

    @Test
    func singleGzipFileIsOneEntry() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = temp.url.appendingPathComponent("notes.txt")
        try Data("plain notes".utf8).write(to: source)
        try ArchiveFixtures.run("/usr/bin/gzip", ["-k", source.path], in: temp.url)
        let provider = try await ArchiveProvider.open(url: temp.url.appendingPathComponent("notes.txt.gz"))
        let items = try await provider.listAll(.root)
        #expect(items.map(\.name) == ["notes.txt"])
        #expect(items.first?.size == 11)
        #expect(try await provider.readAll(VFSPath("/notes.txt")) == Data("plain notes".utf8))
    }

    @Test
    func tarHardLinksReadTheirTargetAndSymlinksStayLinks() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = temp.url.appendingPathComponent("src")
        try ArchiveFixtures.makeTree(["original.txt": "shared data"], in: source)
        try FileManager.default.linkItem(
            at: source.appendingPathComponent("original.txt"), to: source.appendingPathComponent("hard.txt")
        )
        try FileManager.default.createSymbolicLink(
            atPath: source.appendingPathComponent("soft").path, withDestinationPath: "original.txt"
        )
        let output = temp.url.appendingPathComponent("links.tar")
        try ArchiveFixtures.tar(["-cf"], output: output, source: source)
        let provider = try await ArchiveProvider.open(url: output)
        #expect(try await provider.readAll(VFSPath("/hard.txt")) == Data("shared data".utf8))
        #expect(try await provider.readAll(VFSPath("/original.txt")) == Data("shared data".utf8))
        #expect(try await provider.stat(VFSPath("/hard.txt")).size == 11)
        let link = try await provider.stat(VFSPath("/soft"))
        #expect(link.kind == .symlink && link.symlinkTarget == "original.txt")
    }

    @Test
    func isReadOnly() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let provider = try await ArchiveProvider.open(url: Self.makeArchive(.zip, in: temp))
        let file = try VFSPath("/readme.txt")
        #expect(provider.capabilities.isDisjoint(with: .readWrite))
        await #expect(throws: VFSError.self) { _ = try await provider.write(VFSPath("/new"), options: .init()) }
        await #expect(throws: VFSError.self) { try await provider.move(file, to: VFSPath("/x")) }
        await #expect(throws: VFSError.self) { try await provider.delete(file, recursive: false) }
        await #expect(throws: VFSError.self) { try await provider.makeDirectory(VFSPath("/d")) }
        #expect(provider.watch(.root) == nil)
    }

    @Test
    func notAnArchiveFailsToOpen() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("fake.zip")
        try Data("this is not a zip".utf8).write(to: url)
        await #expect(throws: ArchiveError.self) { _ = try await ArchiveProvider.open(url: url) }
    }

    static func nfc(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping
    }
}

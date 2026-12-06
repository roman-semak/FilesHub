import Core
import Foundation
import Testing
import VFS
@testable import Providers

/// Opening archives through the service (local and spooled), and creating them with the encoder.
struct ArchiveServiceTests {
    @Test
    func recognisesArchiveNames() {
        let service = LibArchiveService(localProviderID: nil)
        for name in ["a.zip", "A.ZIP", "b.tar.gz", "c.tgz", "d.7z", "e.tar.xz", "f.gz", "g.tar"] {
            #expect(service.canOpen(name: name), "\(name)")
        }
        for name in ["zip", "notes.txt", "photo.jpg", ".zip", "archive.zipx"] {
            #expect(!service.canOpen(name: name), "\(name)")
        }
        #expect(ArchiveProvider.isSingleCompressedFile("notes.txt.gz"))
        #expect(!ArchiveProvider.isSingleCompressedFile("x.tar.gz"))
        #expect(!ArchiveProvider.isSingleCompressedFile("x.tar.bz2"))
    }

    @Test
    func opensLocalArchiveInPlace() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try ArchiveProviderTests.makeArchive(.zip, in: temp)
        let local = LocalProvider()
        let spool = temp.url.appendingPathComponent("spool")
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: false)
        let service = LibArchiveService(localProviderID: local.id, spoolDirectory: spool)
        let item = try await local.stat(VFSPath(url.path))
        let provider = try await service.open(item, in: local)
        #expect(try await provider.readAll(VFSPath("/readme.txt")) == Data("hello archive".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: spool.path).isEmpty, "nothing is spooled")
    }

    @Test
    func spoolsArchiveFromAnotherProviderAndCleansUp() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try ArchiveProviderTests.makeArchive(.tarGz, in: temp)
        // A second LocalProvider id stands for "a server": the service must not read it in place.
        let remote = LocalProvider(id: ProviderID("remote"))
        let spool = temp.url.appendingPathComponent("spool")
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: false)
        let service = LibArchiveService(localProviderID: ProviderID("local"), spoolDirectory: spool)
        let item = try await remote.stat(VFSPath(url.path))
        var provider: (any FileSystemProvider)? = try await service.open(item, in: remote)
        #expect(try FileManager.default.contentsOfDirectory(atPath: spool.path).count == 1)
        #expect(try await provider?.readAll(VFSPath("/docs/guide.md")) == Data("# Guide".utf8))
        provider = nil
        #expect(try FileManager.default.contentsOfDirectory(atPath: spool.path).isEmpty, "temp copy removed")
    }

    @Test
    func cancelledSpoolLeavesNothing() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = try ArchiveProviderTests.makeArchive(.zip, in: temp)
        let remote = LocalProvider(id: ProviderID("remote"), chunkSize: 16)
        let spool = temp.url.appendingPathComponent("spool")
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: false)
        let service = LibArchiveService(localProviderID: nil, spoolDirectory: spool)
        let item = try await remote.stat(VFSPath(url.path))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.open(item, in: remote)
        }
        await #expect(throws: (any Error).self) { _ = try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: spool.path).isEmpty)
    }

    @Test(arguments: ArchiveFormat.allCases)
    func encoderRoundTrip(_ format: ArchiveFormat) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let encoder = try LibArchiveEncoder(format: format)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let big = Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        var bytes = Data()
        bytes += try encoder.begin(ArchiveEntryHeader(path: "Папка", kind: .directory, modified: modified))
        bytes += try encoder.begin(ArchiveEntryHeader(path: "Папка/ü 🎉.txt", kind: .file, size: 3, modified: modified))
        bytes += try encoder.append(Data("abc".utf8))
        bytes += try encoder.begin(ArchiveEntryHeader(path: "big.bin", kind: .file, size: Int64(big.count)))
        bytes += try encoder.append(big.prefix(1000))
        bytes += try encoder.append(big.dropFirst(1000))
        bytes += try encoder.begin(ArchiveEntryHeader(path: "link", kind: .symlink, symlinkTarget: "big.bin"))
        bytes += try encoder.begin(ArchiveEntryHeader(path: "empty", kind: .directory))
        bytes += try encoder.finish()
        let url = temp.url.appendingPathComponent("made.\(format.fileExtension)")
        try bytes.write(to: url)

        let provider = try await ArchiveProvider.open(url: url)
        #expect(try await provider.listAll(.root).map(\.name).sorted() == ["big.bin", "empty", "link", "Папка"])
        // libarchive on macOS may hand names back decomposed (NFD): find the file by its listed name.
        let folder = try await #require(provider.listAll(.root).first { $0.name.hasSuffix("ка") })
        let unicode = try await #require(provider.listAll(folder.path).first).path
        #expect(unicode.name.precomposedStringWithCanonicalMapping == "ü 🎉.txt")
        #expect(try await provider.readAll(unicode) == Data("abc".utf8))
        #expect(try await provider.stat(unicode).modified == modified)
        #expect(try await provider.readAll(VFSPath("/big.bin")) == big)
        let link = try await provider.stat(VFSPath("/link"))
        #expect(link.kind == .symlink && link.symlinkTarget == "big.bin")
        #expect(try await provider.listAll(VFSPath("/empty")).isEmpty)
    }

    @Test
    func encoderRejectsMoreDataThanDeclared() throws {
        let encoder = try LibArchiveEncoder(format: .tarGzip)
        _ = try encoder.begin(ArchiveEntryHeader(path: "a", kind: .file, size: 2))
        _ = try encoder.append(Data("ab".utf8))
        // tar pads short entries and drops extra bytes; the engine checks sizes itself.
        #expect(throws: (any Error).self) { _ = try encoder.append(Data("c".utf8)) }
    }
}

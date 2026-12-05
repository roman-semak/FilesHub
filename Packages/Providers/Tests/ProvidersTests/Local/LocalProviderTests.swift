import Core
import Foundation
import Testing
import VFS
@testable import Providers

struct LocalProviderTests {
    let provider = LocalProvider()

    @Test func symlinksAreReportedNotFollowed() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let target = try temp.path.appending("target.txt")
        try await provider.writeAll(target, data: Data("hello".utf8))
        let link = try temp.path.appending("link")
        #expect(symlink("target.txt", link.string) == 0)

        let item = try await provider.stat(link)
        #expect(item.kind == .symlink)
        #expect(item.symlinkTarget == "target.txt")
        let listed = try await provider.listAll(temp.path).first { $0.name == "link" }
        #expect(listed?.kind == .symlink)
        #expect(listed?.symlinkTarget == "target.txt")
    }

    @Test func statReportsMetadata() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.path.appending("a.bin")
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try await provider.writeAll(file, data: Data(count: 1234), options: .init(modified: modified))
        let item = try await provider.stat(file)
        #expect(item.kind == .file)
        #expect(item.size == 1234)
        #expect(item.modified == modified)
        #expect(item.permissions == 0o644 & ~UInt16(umaskValue()))
        #expect(try await provider.stat(temp.path).size == nil, "directories have no size")
    }

    @Test func hiddenFlagAndDotfilesAreHidden() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let flagged = try temp.path.appending("flagged")
        try await provider.writeAll(flagged, data: Data())
        try await provider.writeAll(temp.path.appending(".dotfile"), data: Data())
        try await provider.writeAll(temp.path.appending("visible"), data: Data())
        #expect(chflags(flagged.string, UInt32(UF_HIDDEN)) == 0)

        let hidden = try await provider.listAll(temp.path).filter(\.isHidden).map(\.name).sorted()
        #expect(hidden == [".dotfile", "flagged"])
    }

    @Test func unreadableDirectoryThrowsPermissionDenied() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let locked = try temp.path.appending("locked")
        try await provider.makeDirectory(locked)
        #expect(chmod(locked.string, 0) == 0)
        await #expect {
            _ = try await provider.listAll(locked)
        } throws: { error in
            if case VFSError.permissionDenied = error {
                return true
            }
            return false
        }
    }

    @Test func usageSkipsUnreadableSubfoldersButCountsTheRest() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        try await provider.writeAll(temp.path.appending("a"), data: Data(count: 5))
        let locked = try temp.path.appending("locked")
        try await provider.makeDirectory(locked)
        try await provider.writeAll(locked.appending("hidden"), data: Data(count: 100))
        #expect(chmod(locked.string, 0) == 0)

        let usage = try await provider.usage(of: temp.path)
        #expect(usage == DirectoryUsage(bytes: 5, files: 1, folders: 1))
    }

    @Test func decomposedUnicodeNameRoundTrips() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let nfd = "Йо\u{301}гурт-cafe\u{301}.txt" // combining accents (NFD)
        try await provider.writeAll(temp.path.appending(nfd), data: Data("x".utf8))
        let names = try await provider.listAll(temp.path).map(\.name)
        #expect(names.count == 1)
        // APFS stores the name as given, so the listed bytes match what was written.
        #expect(names.first.map { Array($0.utf8) } == Array(nfd.utf8))
        #expect(try await provider.readAll(temp.path.appending(nfd)) == Data("x".utf8))
    }

    @Test func readOfDirectoryThrowsIsADirectory() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        await #expect {
            _ = try await provider.readAll(temp.path)
        } throws: { error in
            if case VFSError.isADirectory = error {
                return true
            }
            return false
        }
    }

    @Test func errnoMapping() throws {
        let path = try VFSPath("/x")
        #expect(VFSError.posix(EACCES, path: path).isPermissionDenied)
        #expect(VFSError.posix(EPERM, path: path).isPermissionDenied)
        if case .underlying = VFSError.posix(EIO, path: path) {} else {
            Issue.record("EIO must be wrapped as .underlying")
        }
    }
}

func umaskValue() -> mode_t {
    let current = umask(0)
    umask(current)
    return current
}

extension VFSError {
    var isPermissionDenied: Bool {
        if case .permissionDenied = self {
            return true
        }
        return false
    }
}

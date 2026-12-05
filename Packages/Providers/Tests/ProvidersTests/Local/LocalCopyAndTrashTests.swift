import Core
import Foundation
import Providers
import Testing
import VFS

/// `LocalProvider.copy` and `trash` beyond the shared contract. Temp dirs only.
struct LocalCopyAndTrashTests {
    let provider = LocalProvider()

    @Test func copyKeepsExtendedAttributesPermissionsAndDates() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = try temp.path.appending("tagged.txt")
        try await provider.writeAll(source, data: Data("hello".utf8))
        let value = Data("dualpane".utf8)
        let set = value
            .withUnsafeBytes { setxattr(source.string, "app.dualpane.test", $0.baseAddress, value.count, 0, 0) }
        #expect(set == 0)
        chmod(source.string, 0o640)
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: source.string)

        let copy = try temp.path.appending("copy.txt")
        try await provider.copy(source, to: copy, options: .init(), progress: { _ in })

        var buffer = [UInt8](repeating: 0, count: 64)
        let length = getxattr(copy.string, "app.dualpane.test", &buffer, buffer.count, 0, 0)
        #expect(length == value.count)
        #expect(Data(buffer.prefix(max(0, length))) == value)
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.string)
        #expect((attributes[.posixPermissions] as? Int) == 0o640)
        #expect((attributes[.modificationDate] as? Date) == old)
    }

    @Test func copyOfSymlinkCopiesTheLink() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let link = try temp.path.appending("link")
        #expect(symlink("/nonexistent/target", link.string) == 0)
        let copy = try temp.path.appending("link copy")
        try await provider.copy(link, to: copy, options: .init(), progress: { _ in })
        #expect(try await provider.stat(copy).kind == .symlink)
    }

    @Test func copyIntoMissingFolderFailsAndLeavesNothing() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = try temp.path.appending("a.txt")
        try await provider.writeAll(source, data: Data("a".utf8))
        let missing = try temp.path.appending("missing").appending("a.txt")
        await #expect(throws: VFSError.self) {
            try await provider.copy(source, to: missing, options: .init(), progress: { _ in })
        }
        #expect(try await provider.listAll(temp.path).map(\.name) == ["a.txt"])
    }

    @Test func copyRejectsUnreadableSourceWithoutLeavingTemp() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let source = try temp.path.appending("secret.txt")
        try await provider.writeAll(source, data: Data("s".utf8))
        chmod(source.string, 0o000)
        await #expect(throws: VFSError.self) {
            try await provider.copy(source, to: temp.path.appending("copy.txt"), options: .init(), progress: { _ in })
        }
        #expect(try await provider.listAll(temp.path).map(\.name) == ["secret.txt"])
    }

    @Test func trashThenPutBack() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.path.appending("trash-me-\(UUID().uuidString.prefix(6)).txt")
        try await provider.writeAll(file, data: Data("x".utf8))
        let location = try #require(try await provider.trash(file))
        #expect(location.string.contains(".Trash"))
        await #expect(throws: VFSError.self) { _ = try await provider.stat(file) }
        // Put Back = move from the reported location; this also removes it from the real Trash.
        try await provider.move(location, to: file)
        #expect(try await provider.readAll(file) == Data("x".utf8))
    }
}

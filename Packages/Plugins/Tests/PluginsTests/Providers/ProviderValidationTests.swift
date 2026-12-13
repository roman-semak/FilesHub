import Core
import Foundation
import Testing
import VFS
@testable import Plugins

/// Nothing a script returns is trusted (ADR 0019).
struct ProviderValidationTests {
    private static func listing(_ entries: String) -> String {
        """
        dualpane.registerProvider("fs", {
          list: function () { return \(entries); },
          stat: function () { return { kind: "directory" }; },
          read: function (path, offset, length) {
            if (path === "/big") { return new Uint8Array(length + 1); }
            if (path === "/text") { return "not bytes"; }
            return new Uint8Array(0);
          }
        });
        """
    }

    private func expectInvalid(_ entries: String) async throws {
        let (provider, _) = try await ProviderFixture.inline(Self.listing(entries), hosts: [])
        await #expect(throws: VFSError.self, "\(entries) must be refused") { try await provider.listAll(.root) }
    }

    @Test(arguments: [
        #"[{ name: "a/b", kind: "file" }]"#,
        #"[{ name: "..", kind: "directory" }]"#,
        #"[{ name: ".", kind: "directory" }]"#,
        #"[{ name: "", kind: "file" }]"#,
        #"[{ name: "a\nb", kind: "file" }]"#,
        #"[{ name: "a\u0000b", kind: "file" }]"#,
        #"[{ name: 42, kind: "file" }]"#,
        #"[{ name: "a", kind: "folder" }]"#,
        #"[{ name: "a" }]"#,
        #"[{ name: "a", kind: "file", size: -1 }]"#,
        #"[{ name: "a", kind: "file", size: 1.5 }]"#,
        #"[{ name: "a", kind: "file", size: "12" }]"#,
        #"[{ name: "a", kind: "file", modified: "yesterday" }]"#,
        #"[{ name: "a", kind: "file", permissions: 99999 }]"#,
        #"[{ name: "a", kind: "file", hidden: "yes" }]"#,
        #"[{ name: "a", kind: "file" }, { name: "a", kind: "directory" }]"#,
        #"[{ name: "x".repeat(2000), kind: "file" }]"#,
        #"{ items: [], cursor: 5 }"#,
        #""a string""#,
        #"[null]"#,
        #"new Array(1001).fill(0).map(function (_, i) { return { name: "f" + i, kind: "file" }; })"#,
    ])
    func refusesBadListings(entries: String) async throws {
        try await expectInvalid(entries)
    }

    @Test func refusesHugeListingsAcrossPages() async throws {
        let (provider, _) = try await ProviderFixture.inline("""
        dualpane.registerProvider("fs", {
          list: function (path, cursor) {
            var page = Number(cursor || 0);
            var items = [];
            for (var i = 0; i < 1000; i++) { items.push({ name: "p" + page + "-" + i, kind: "file" }); }
            return { items: items, cursor: String(page + 1) };
          },
          stat: function () { return { kind: "directory" }; },
          read: function () { return new Uint8Array(0); }
        });
        """, hosts: [])
        await #expect(throws: VFSError.self) { try await provider.listAll(.root) }
    }

    @Test func acceptsWellFormedEntries() async throws {
        let (provider, _) = try await ProviderFixture.inline(Self.listing("""
        [{ name: "a.txt", kind: "file", size: 3, modified: 1700000000000, permissions: 420 },
         { name: "Docs", kind: "directory", size: 99, modified: "2024-01-02T03:04:05.678Z" },
         { name: ".hidden", kind: "file" }, { name: "l", kind: "symlink", symlinkTarget: "../x" }]
        """), hosts: [])
        let items = try await provider.listAll(.root).sorted { $0.name < $1.name }
        #expect(items.map(\.name) == [".hidden", "Docs", "a.txt", "l"])
        #expect(items[0].isHidden)
        #expect(items[1].size == nil, "folders have no size")
        #expect(items[1].modified != nil)
        #expect(items[2].size == 3)
        #expect(items[2].permissions == 0o644)
        #expect(items[2].modified == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(items[3].symlinkTarget == "../x")
    }

    @Test func refusesReadsThatAreTooLongOrNotBytes() async throws {
        let (provider, _) = try await ProviderFixture.inline(Self.listing("[]"), hosts: [])
        await #expect(throws: VFSError.self) { try await provider.readAll(VFSPath("/big")) }
        await #expect(throws: VFSError.self) { try await provider.readAll(VFSPath("/text")) }
        #expect(try await provider.readAll(VFSPath("/empty")).isEmpty)
    }

    @Test func refusesUnsupportedChangesWithoutCallingTheScript() async throws {
        let (provider, _) = try await ProviderFixture.inline(Self.listing("[]"), hosts: [])
        #expect(provider.capabilities == [.randomAccess])
        await #expect(throws: VFSError.self) { try await provider.write(VFSPath("/f"), options: .init()) }
        await #expect(throws: VFSError.self) { try await provider.makeDirectory(VFSPath("/d")) }
        await #expect(throws: VFSError.self) { try await provider.move(VFSPath("/a"), to: VFSPath("/b")) }
        await #expect(throws: VFSError.self) { try await provider.delete(VFSPath("/a"), recursive: true) }
    }
}

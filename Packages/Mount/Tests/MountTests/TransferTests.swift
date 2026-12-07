import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

struct TransferTests {
    private let destination = "http://127.0.0.1:8080/Vol"

    @Test func mkcolAndDelete() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = await TestHTTP.exchange(
            [
                TestHTTP.request("MKCOL", "/Vol/docs/New%20Folder"),
                TestHTTP.request("MKCOL", "/Vol/docs/New%20Folder"),
                TestHTTP.request("MKCOL", "/Vol/nope/child"),
                TestHTTP.request("MKCOL", "/Vol/docs/withbody", body: Data("<x/>".utf8)),
                TestHTTP.request("DELETE", "/Vol/docs"),
                TestHTTP.request("DELETE", "/Vol/docs"),
                TestHTTP.request("DELETE", "/Vol/"),
            ],
            provider: provider
        )
        #expect(responses.map(\.status) == [201, 405, 409, 415, 204, 404, 403])
        #expect(try await provider.listAll(.root).isEmpty, "DELETE of a folder is recursive")
    }

    @Test func moveRenames() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let response = await TestHTTP.send(
            "MOVE", "/Vol/docs/a%20b.txt", headers: [("Destination", destination + "/docs/sub/R%26D.txt")], to: provider
        )
        #expect(response.status == 201)
        #expect(try await provider.readAll(VFSPath("/docs/sub/R&D.txt")) == Data("hello world".utf8))
        await #expect(throws: VFSError.self) { try await provider.stat(VFSPath("/docs/a b.txt")) }
    }

    @Test func moveOverwriteRules() async throws {
        let provider = try await TestHTTP.sampleProvider()
        try await provider.writeAll(VFSPath("/docs/b.txt"), data: Data("old".utf8))
        let refused = await TestHTTP.send(
            "MOVE", "/Vol/docs/a%20b.txt",
            headers: [("Destination", "/Vol/docs/b.txt"), ("Overwrite", "F")], to: provider
        )
        #expect(refused.status == 412)
        #expect(try await provider.readAll(VFSPath("/docs/b.txt")) == Data("old".utf8))

        let replaced = await TestHTTP.send(
            "MOVE", "/Vol/docs/a%20b.txt", headers: [("Destination", "/Vol/docs/b.txt")], to: provider
        )
        #expect(replaced.status == 204)
        #expect(try await provider.readAll(VFSPath("/docs/b.txt")) == Data("hello world".utf8))
        let names = try await provider.listAll(VFSPath("/docs")).map(\.name).sorted()
        #expect(names == ["b.txt", "sub"], "the backup of the replaced file is gone")
    }

    @Test func failedReplaceRestoresDestination() async throws {
        let base = try await TestHTTP.sampleProvider()
        try await base.writeAll(VFSPath("/docs/b.txt"), data: Data("old".utf8))
        // Moving the source fails after the destination was moved aside.
        let provider = try FaultyProvider(
            base: base, faults: [Fault(.move, path: VFSPath("/docs/a b.txt"), effect: .fail(.cancelled))]
        )
        let response = await TestHTTP.send(
            "MOVE", "/Vol/docs/a%20b.txt", headers: [("Destination", "/Vol/docs/b.txt")], to: provider
        )
        #expect(response.status == 503)
        #expect(try await base.readAll(VFSPath("/docs/b.txt")) == Data("old".utf8))
        #expect(try await base.listAll(VFSPath("/docs")).count == 3, "no backup left behind")

        // A copy that fails mid-stream over an existing folder restores the folder.
        let failingRead = FaultyProvider(base: base, faults: [Fault(.readChunk, after: 1)])
        let copy = await TestHTTP.send(
            "COPY",
            "/Vol/docs/a%20b.txt",
            headers: [("Destination", "/Vol/docs/sub")],
            to: failingRead
        )
        #expect(copy.status == 403)
        #expect(try await base.stat(VFSPath("/docs/sub")).kind == .directory)
        #expect(try await base.listAll(VFSPath("/docs")).count == 3)
    }

    @Test func readOnlyProviderRefusesWrites() async throws {
        let provider = try await FaultyProvider(base: TestHTTP.sampleProvider(), hiding: .readWrite)
        let responses = await TestHTTP.exchange(
            [
                TestHTTP.request("PUT", "/Vol/x", body: Data("x".utf8)),
                TestHTTP.request("MKCOL", "/Vol/y"),
                TestHTTP.request("DELETE", "/Vol/docs"),
                TestHTTP.request("MOVE", "/Vol/docs", headers: [("Destination", "/Vol/z")]),
                TestHTTP.request("GET", "/Vol/docs/a%20b.txt"),
            ],
            provider: provider
        )
        #expect(responses.map(\.status) == [403, 403, 403, 403, 200])
    }

    @Test func moveRefusals() async throws {
        let provider = try await TestHTTP.sampleProvider()
        #expect(await TestHTTP.send("MOVE", "/Vol/docs", headers: [("Destination", "/Vol/docs/sub/x")], to: provider)
            .status == 403)
        #expect(await TestHTTP.send(
            "MOVE",
            "/Vol/docs",
            headers: [("Destination", "http://evil/Other/x")],
            to: provider
        )
        .status == 502)
        #expect(await TestHTTP.send("MOVE", "/Vol/docs", to: provider).status == 400)
        #expect(await TestHTTP.send("MOVE", "/Vol/docs/a%20b.txt", headers: [("Destination", "/Vol/._x")], to: provider)
            .status == 403)
    }

    @Test func copyFolderDeepAndShallow() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let deep = await TestHTTP.send("COPY", "/Vol/docs", headers: [("Destination", "/Vol/copy")], to: provider)
        #expect(deep.status == 201)
        #expect(try await provider.readAll(VFSPath("/copy/a b.txt")) == Data("hello world".utf8))
        #expect(try await provider.stat(VFSPath("/copy/sub")).kind == .directory)
        #expect(try await provider.readAll(VFSPath("/docs/a b.txt")) == Data("hello world".utf8), "source kept")

        let shallow = await TestHTTP.send(
            "COPY", "/Vol/docs", headers: [("Destination", "/Vol/empty"), ("Depth", "0")], to: provider
        )
        #expect(shallow.status == 201)
        #expect(try await provider.listAll(VFSPath("/empty")).isEmpty)
    }

    @Test func copyFileOverExistingFile() async throws {
        let provider = try await TestHTTP.sampleProvider()
        try await provider.writeAll(VFSPath("/docs/b.txt"), data: Data("old".utf8))
        let response = await TestHTTP.send(
            "COPY", "/Vol/docs/a%20b.txt", headers: [("Destination", "/Vol/docs/b.txt")], to: provider
        )
        #expect(response.status == 204)
        #expect(try await provider.readAll(VFSPath("/docs/b.txt")) == Data("hello world".utf8))
    }

    @Test func unicodeNormalizationFallback() async throws {
        let provider = try await TestHTTP.sampleProvider()
        try await provider.writeAll(VFSPath("/docs/caf\u{E9}.txt"), data: Data("nfc".utf8)) // NFC on the server
        let nfd = "/Vol/docs/" + DAVPaths.encode("cafe\u{301}.txt") // macOS asks in NFD
        let response = await TestHTTP.send("GET", nfd, to: provider)
        #expect(response.text == "nfc")
    }
}

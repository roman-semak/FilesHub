import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

struct ReadWriteTests {
    @Test func getWholeFileAndRanges() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let full = await TestHTTP.send("GET", "/Vol/docs/a%20b.txt", to: provider)
        #expect(full.status == 200)
        #expect(full.text == "hello world")
        #expect(full.headers["Accept-Ranges"] == "bytes")
        #expect(full.headers["ETag"] != nil)

        let range = await TestHTTP.send("GET", "/Vol/docs/a%20b.txt", headers: [("Range", "bytes=6-")], to: provider)
        #expect(range.status == 206)
        #expect(range.text == "world")
        #expect(range.headers["Content-Range"] == "bytes 6-10/11")

        let suffix = await TestHTTP.send("GET", "/Vol/docs/a%20b.txt", headers: [("Range", "bytes=-3")], to: provider)
        #expect(suffix.text == "rld")

        let bad = await TestHTTP.send("GET", "/Vol/docs/a%20b.txt", headers: [("Range", "bytes=50-")], to: provider)
        #expect(bad.status == 416)
        #expect(bad.headers["Content-Range"] == "bytes */11")

        let several = await TestHTTP.send(
            "GET",
            "/Vol/docs/a%20b.txt",
            headers: [("Range", "bytes=0-1,4-5")],
            to: provider
        )
        #expect(several.status == 200)
        #expect(several.text == "hello world")
    }

    @Test func headAndFolders() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let head = await TestHTTP.send("HEAD", "/Vol/docs/a%20b.txt", to: provider)
        #expect(head.status == 200)
        #expect(head.headers["Content-Length"] == "11")
        #expect(head.body.isEmpty)
        #expect(await TestHTTP.send("GET", "/Vol/docs/", to: provider).status == 405)
        #expect(await TestHTTP.send("GET", "/Vol/docs/missing", to: provider).status == 404)
    }

    @Test func putStreamsChunkedBody() async throws {
        let provider = try await TestHTTP.sampleProvider()
        var request = TestHTTP.request("PUT", "/Vol/docs/new%20file.bin", headers: [("Transfer-Encoding", "chunked")])
        request.append(Data("4\r\nabcd\r\n3\r\nefg\r\n0\r\n\r\n".utf8))
        let responses = await TestHTTP.exchange([request], provider: provider)
        #expect(responses.map(\.status) == [201])
        #expect(try await provider.readAll(VFSPath("/docs/new file.bin")) == Data("abcdefg".utf8))
    }

    @Test func putReplacesAndHonoursIfNoneMatch() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let replaced = await TestHTTP.send("PUT", "/Vol/docs/a%20b.txt", body: Data("new".utf8), to: provider)
        #expect(replaced.status == 204)
        #expect(try await provider.readAll(VFSPath("/docs/a b.txt")) == Data("new".utf8))
        let refused = await TestHTTP.send(
            "PUT", "/Vol/docs/a%20b.txt", headers: [("If-None-Match", "*")], body: Data("x".utf8), to: provider
        )
        #expect(refused.status == 412)
        #expect(try await provider.readAll(VFSPath("/docs/a b.txt")) == Data("new".utf8))
    }

    @Test func abortedPutLeavesNoFileAndKeepsOldContent() async throws {
        let provider = try await TestHTTP.sampleProvider()
        // The client promises 100 bytes, sends 10 and disconnects.
        var cut = TestHTTP.request("PUT", "/Vol/docs/partial.bin", headers: [("Content-Length", "100")])
        cut.append(Data(count: 10))
        let responses = await TestHTTP.exchange([cut], provider: provider)
        #expect(responses.first?.status == 400)
        await #expect(throws: VFSError.self) { try await provider.stat(VFSPath("/docs/partial.bin")) }
        #expect(try await provider.listAll(VFSPath("/docs")).count == 2, "no temp file left either")

        var overwrite = TestHTTP.request("PUT", "/Vol/docs/a%20b.txt", headers: [("Transfer-Encoding", "chunked")])
        overwrite.append(Data("5\r\nHELLO\r\n".utf8)) // no final chunk
        _ = await TestHTTP.exchange([overwrite], provider: provider)
        #expect(try await provider.readAll(VFSPath("/docs/a b.txt")) == Data("hello world".utf8))
    }

    @Test func putErrors() async throws {
        let provider = try await TestHTTP.sampleProvider()
        #expect(await TestHTTP.send("PUT", "/Vol/missing/x", body: Data("x".utf8), to: provider).status == 409)
        #expect(await TestHTTP.send("PUT", "/Vol/docs/sub", body: Data("x".utf8), to: provider).status == 405)
        #expect(await TestHTTP.send(
            "PUT", "/Vol/docs/x", headers: [("Content-Range", "bytes 0-0/2")], body: Data("x".utf8), to: provider
        ).status == 400)
    }

    @Test func expectContinue() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let request = TestHTTP.request(
            "PUT",
            "/Vol/c.txt",
            headers: [("Expect", "100-continue")],
            body: Data("abc".utf8)
        )
        let channel = MemoryChannel([request])
        let session = HTTPSession(
            channel: channel, handler: DAVHandler(provider: provider, root: .root, volumeName: "Vol"),
            authenticator: RequestAuthenticator(credentials: TestHTTP.credentials), allowedHosts: []
        )
        await session.run()
        let text = await String(bytes: channel.output, encoding: .utf8) ?? ""
        #expect(text.hasPrefix("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 201 Created"))
    }

    @Test func metadataStaysInMemory() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = await TestHTTP.exchange(
            [
                TestHTTP.request("PUT", "/Vol/docs/._a%20b.txt", body: Data("xattrs".utf8)),
                TestHTTP.request("PUT", "/Vol/docs/.DS_Store", body: Data("view".utf8)),
                TestHTTP.request("PROPFIND", "/Vol/docs/", headers: [("Depth", "1")]),
                TestHTTP.request("GET", "/Vol/docs/._a%20b.txt"),
                TestHTTP.request("MKCOL", "/Vol/.Trashes"),
                TestHTTP.request("DELETE", "/Vol/docs/.DS_Store"),
            ],
            provider: provider
        )
        #expect(responses.map(\.status) == [201, 201, 207, 200, 403, 204])
        #expect(responses[2].text.contains("._a%20b.txt"))
        #expect(responses[3].text == "xattrs")
        let names = try await provider.listAll(VFSPath("/docs")).map(\.name).sorted()
        #expect(names == ["a b.txt", "sub"], "nothing reached the provider")
    }

    @Test func remoteMetadataFilesAreHidden() async throws {
        let provider = try await TestHTTP.sampleProvider()
        try await provider.writeAll(VFSPath("/docs/.DS_Store"), data: Data("theirs".utf8))
        let listing = await TestHTTP.send("PROPFIND", "/Vol/docs/", headers: [("Depth", "1")], to: provider)
        #expect(!listing.text.contains(".DS_Store"))
        #expect(await TestHTTP.send("GET", "/Vol/docs/.DS_Store", to: provider).status == 404)
    }
}

import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

struct PropfindTests {
    @Test func pathsRoundTripAwkwardNames() throws {
        let paths = try DAVPaths(root: VFSPath("/srv/data"), volumeName: "My Vol")
        for name in ["a b.txt", "R&D <draft>.md", "100% #1?.txt", "Звіт ü é.pdf", "e\u{301}", "+;=@,'\"", "~-._"] {
            let path = try VFSPath("/srv/data/dir").appending(name)
            let href = paths.href(for: path, isCollection: false)
            #expect(href.hasPrefix("/My%20Vol/dir/"))
            #expect(!href.contains(" ") && !href.contains("&") && !href.contains("#") && !href.contains("?"))
            let back = try #require(paths.path(for: href))
            #expect(back == path, "\(name)")
        }
        #expect(try paths.href(for: VFSPath("/srv/data"), isCollection: true) == "/My%20Vol/")
        #expect(try paths.href(for: VFSPath("/srv/data/d"), isCollection: true) == "/My%20Vol/d/")
    }

    @Test func pathsRejectEscapesAndForeignTargets() throws {
        let paths = DAVPaths(root: .root, volumeName: "Vol")
        #expect(paths.path(for: "/Vol") == .root)
        #expect(paths.path(for: "/Vol/") == .root)
        #expect(paths.path(for: "/Vol/a/../../etc") == nil)
        #expect(paths.path(for: "/Vol/a%2Fb") == nil) // encoded slash inside a name
        #expect(paths.path(for: "/Vol/a%00b") == nil)
        #expect(paths.path(for: "/Vol/%E0%A4") == nil) // invalid UTF-8
        #expect(paths.path(for: "/Other/a") == nil)
        #expect(try paths.path(for: "/Vol/a%20b?x=1") == VFSPath("/a b"))
        #expect(try paths.path(for: "http://127.0.0.1:9/Vol/x%26y") == VFSPath("/x&y"))
        #expect(try paths.path(for: "/V%6Fl/x") == VFSPath("/x"), "decoded comparison")
    }

    @Test func depthZero() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let response = await TestHTTP.send("PROPFIND", "/Vol/docs/a%20b.txt", headers: [("Depth", "0")], to: provider)
        #expect(response.status == 207)
        #expect(response.text.contains("<D:href>/Vol/docs/a%20b.txt</D:href>"))
        #expect(response.text.contains("<D:displayname>a b</D:displayname>") == false)
        #expect(response.text.contains("<D:displayname>a b.txt</D:displayname>"))
        #expect(response.text.contains("<D:getcontentlength>11</D:getcontentlength>"))
        #expect(response.text.contains("<D:resourcetype/>"))
        #expect(response.text.components(separatedBy: "<D:response>").count == 2)
    }

    @Test func depthOneListsChildrenStreamed() async throws {
        let provider = try await TestHTTP.sampleProvider()
        try await provider.writeAll(VFSPath("/docs/R&D <1>.txt"), data: Data("x".utf8))
        try await provider.writeAll(VFSPath("/docs/Звіт.txt"), data: Data())
        let response = await TestHTTP.send("PROPFIND", "/Vol/docs/", headers: [("Depth", "1")], to: provider)
        #expect(response.status == 207)
        #expect(response.headers["Transfer-Encoding"] == "chunked")
        let xml = response.text
        #expect(xml.components(separatedBy: "<D:response>").count == 6) // folder + 4 children
        #expect(xml.contains("<D:href>/Vol/docs/</D:href>"))
        #expect(xml.contains("<D:href>/Vol/docs/sub/</D:href>"))
        #expect(xml.contains("<D:collection/>"))
        #expect(xml.contains("<D:displayname>R&amp;D &lt;1&gt;.txt</D:displayname>"))
        #expect(xml.contains("<D:href>/Vol/docs/R%26D%20%3C1%3E.txt</D:href>"))
        #expect(xml.contains("<D:href>/Vol/docs/%D0%97%D0%B2%D1%96%D1%82.txt</D:href>"))
        // The whole body is well-formed XML.
        #expect(XMLParser(data: response.body).parse())
    }

    @Test func rootReportsQuota() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let response = await TestHTTP.send("PROPFIND", "/Vol/", headers: [("Depth", "0")], to: provider)
        #expect(response.text.contains("quota-available-bytes"))
    }

    @Test func infinityAndMissingDepthRefused() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let infinite = await TestHTTP.send("PROPFIND", "/Vol/", headers: [("Depth", "infinity")], to: provider)
        #expect(infinite.status == 403)
        #expect(infinite.text.contains("propfind-finite-depth"))
        let missing = await TestHTTP.send("PROPFIND", "/Vol/", to: provider)
        #expect(missing.status == 403)
    }

    @Test func notFoundAndOutsideVolume() async throws {
        let provider = try await TestHTTP.sampleProvider()
        #expect(await TestHTTP.send("PROPFIND", "/Vol/nope", headers: [("Depth", "0")], to: provider).status == 404)
        #expect(await TestHTTP.send("PROPFIND", "/Elsewhere/", headers: [("Depth", "0")], to: provider).status == 404)
        #expect(await TestHTTP.send("PROPFIND", "/Vol/docs/../..", headers: [("Depth", "0")], to: provider)
            .status == 404)
    }

    @Test func servesASubfolderAsRoot() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = try await TestHTTP.exchange(
            [TestHTTP.request("PROPFIND", "/Vol/", headers: [("Depth", "1")])], provider: provider,
            root: VFSPath("/docs")
        )
        let xml = responses.first?.text ?? ""
        #expect(xml.contains("<D:href>/Vol/a%20b.txt</D:href>"))
        #expect(xml.contains("<D:href>/Vol/sub/</D:href>"))
    }

    @Test func requestBodyIsReadAndIgnored() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let body = Data("<?xml version=\"1.0\"?><D:propfind xmlns:D=\"DAV:\"><D:allprop/></D:propfind>".utf8)
        let responses = await TestHTTP.exchange(
            [
                TestHTTP.request("PROPFIND", "/Vol/docs", headers: [("Depth", "0")], body: body),
                TestHTTP.request("PROPFIND", "/Vol/docs", headers: [("Depth", "0")], body: body),
            ],
            provider: provider
        )
        #expect(responses.map(\.status) == [207, 207])
    }
}

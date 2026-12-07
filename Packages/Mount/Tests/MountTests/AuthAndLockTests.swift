import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Mount

struct AuthAndLockTests {
    @Test func missingOrWrongCredentialsGet401WithBothChallenges() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let wrong = "Basic " + Data("tester:nope".utf8).base64EncodedString()
        let responses = await TestHTTP.exchange(
            [
                TestHTTP.request("GET", "/Vol/docs/a%20b.txt", auth: false),
                TestHTTP.request("GET", "/Vol/docs/a%20b.txt", headers: [("Authorization", wrong)], auth: false),
                TestHTTP.request("GET", "/Vol/docs/a%20b.txt", headers: [("Authorization", "Bearer x")], auth: false),
            ],
            provider: provider
        )
        #expect(responses.map(\.status) == [401, 401, 401])
        let challenges = responses[0].headers.values("WWW-Authenticate")
        #expect(challenges.count == 2)
        #expect(challenges[0].hasPrefix("Digest "))
        #expect(challenges[1].hasPrefix("Basic "))
        #expect(!responses[0].text.contains("hello"))
    }

    @Test func unauthenticatedPutWritesNothing() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = await TestHTTP.exchange(
            [TestHTTP.request("PUT", "/Vol/evil.txt", body: Data("x".utf8), auth: false)], provider: provider
        )
        #expect(responses.map(\.status) == [401])
        await #expect(throws: VFSError.self) { try await provider.stat(VFSPath("/evil.txt")) }
    }

    @Test func foreignHostIsRefused() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = await TestHTTP.exchange(
            [TestHTTP.request("GET", "/Vol/docs/a%20b.txt", host: "attacker.example:8080")], provider: provider
        )
        #expect(responses.map(\.status) == [421])
    }

    @Test func digestAuthentication() throws {
        let authenticator = RequestAuthenticator(credentials: TestHTTP.credentials)
        let uri = "/Vol/docs/"
        let fields = ["uri": uri, "nonce": authenticator.nonce, "qop": "auth", "nc": "00000001", "cnonce": "abc"]
        let response = try #require(RequestAuthenticator.digestResponse(
            credentials: TestHTTP.credentials, realm: "DualPane", method: "PROPFIND", fields: fields
        ))
        let header = "Digest username=\"tester\", realm=\"DualPane\", nonce=\"\(authenticator.nonce)\", "
            + "uri=\"\(uri)\", qop=auth, nc=00000001, cnonce=\"abc\", response=\"\(response)\", algorithm=MD5"
        #expect(authenticator.isAuthorized(method: "PROPFIND", authorization: header))
        #expect(!authenticator.isAuthorized(method: "DELETE", authorization: header), "method is signed")
        let otherNonce = header.replacingOccurrences(of: authenticator.nonce, with: "0000")
        #expect(!authenticator.isAuthorized(method: "PROPFIND", authorization: otherNonce))
        let wrongUser = MountCredentials(user: "tester", password: "other")
        let forged = try #require(RequestAuthenticator.digestResponse(
            credentials: wrongUser, realm: "DualPane", method: "PROPFIND", fields: fields
        ))
        #expect(!authenticator.isAuthorized(
            method: "PROPFIND", authorization: header.replacingOccurrences(of: response, with: forged)
        ))
    }

    @Test func parameterParsingHandlesQuotes() {
        let fields = RequestAuthenticator.parseParameters("a=\"x, \\\"y\\\"\", b=plain ,c=\"\"")
        #expect(fields["a"] == "x, \"y\"")
        #expect(fields["b"] == "plain")
        #expect(fields["c"]?.isEmpty == true)
    }

    @Test func randomCredentialsAreUniqueAndRedacted() {
        let first = MountCredentials.random()
        let second = MountCredentials.random()
        #expect(first != second)
        #expect(first.password.count >= 40)
        #expect(!first.description.contains(first.password))
        #expect(!String(reflecting: first).contains(first.password))
    }

    @Test func lockCreatesRefreshesAndUnlocks() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let handler = DAVHandler(provider: provider, root: .root, volumeName: "Vol")
        let lockBody = Data("""
        <?xml version="1.0"?><D:lockinfo xmlns:D="DAV:"><D:lockscope><D:exclusive/></D:lockscope>\
        <D:locktype><D:write/></D:locktype></D:lockinfo>
        """.utf8)
        let created = await TestHTTP.exchange(
            [
                TestHTTP.request(
                    "LOCK", "/Vol/docs/new.txt", headers: [("Timeout", "Second-120"), ("Depth", "0")], body: lockBody
                ),
            ],
            handler: handler
        )
        #expect(created.first?.status == 201)
        let token = try #require(created.first?.headers["Lock-Token"])
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        #expect(token.hasPrefix("opaquelocktoken:"))
        #expect(created.first?.text.contains("<D:timeout>Second-120</D:timeout>") == true)
        #expect(
            try await provider.readAll(VFSPath("/docs/new.txt")).isEmpty,
            "locking a new name creates an empty file"
        )

        let later = await TestHTTP.exchange(
            [
                TestHTTP.request("LOCK", "/Vol/docs/new.txt", headers: [("If", "(<\(token)>)")]),
                TestHTTP.request("LOCK", "/Vol/docs/new.txt", headers: [("If", "(<opaquelocktoken:bogus>)")]),
                TestHTTP.request("UNLOCK", "/Vol/docs/new.txt", headers: [("Lock-Token", "<\(token)>")]),
            ],
            handler: handler
        )
        #expect(later.map(\.status) == [200, 412, 204])
        #expect(await handler.locks.isEmpty)
    }

    @Test func proppatchIsAcceptedAndIgnored() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let body = Data("""
        <?xml version="1.0"?><D:propertyupdate xmlns:D="DAV:" xmlns:Z="urn:schemas-microsoft-com:">\
        <D:set><D:prop><Z:Win32LastModifiedTime>x</Z:Win32LastModifiedTime></D:prop></D:set></D:propertyupdate>
        """.utf8)
        let response = await TestHTTP.send("PROPPATCH", "/Vol/docs/a%20b.txt", body: body, to: provider)
        #expect(response.status == 207)
        #expect(response.text.contains("Win32LastModifiedTime"))
        #expect(response.text.contains("HTTP/1.1 200 OK"))
        let broken = await TestHTTP.send("PROPPATCH", "/Vol/docs/a%20b.txt", body: Data("<a>".utf8), to: provider)
        #expect(broken.status == 400)
    }

    @Test func timeoutHeader() {
        #expect(LockTable.timeout(from: nil) == 600)
        #expect(LockTable.timeout(from: "Second-30") == 30)
        #expect(LockTable.timeout(from: "Infinite, Second-4100000000") == 3600)
        #expect(LockTable.timeout(from: "Second-99999") == 3600)
    }
}

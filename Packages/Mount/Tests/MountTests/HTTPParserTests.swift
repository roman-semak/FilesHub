import Foundation
import Testing
@testable import Mount

struct HTTPParserTests {
    private func head(_ text: String) throws(HTTPParseError) -> HTTPRequestHead {
        try HTTPRequestHead.parse(Data(text.utf8))
    }

    @Test func parsesRequestLineAndHeaders() throws {
        let parsed = try head("PROPFIND /Vol/a%20b HTTP/1.1\r\nHost: x\r\ndepth:  1 \r\nContent-Length: 12")
        #expect(parsed.method == "PROPFIND")
        #expect(parsed.target == "/Vol/a%20b")
        #expect(parsed.headers["DEPTH"] == "1")
        #expect(parsed.framing == .length(12))
        #expect(parsed.keepAlive)
    }

    @Test func http10ClosesUnlessKeepAlive() throws {
        #expect(try !head("GET / HTTP/1.0\r\nHost: x").keepAlive)
        #expect(try head("GET / HTTP/1.0\r\nConnection: keep-alive").keepAlive)
        #expect(try !head("GET / HTTP/1.1\r\nConnection: close").keepAlive)
    }

    @Test(arguments: [
        "GET /\r\nHost: x", // no version
        "GET  / HTTP/1.1", // double space
        "G@T / HTTP/1.1", // bad method token
        "GET / HTTP/1.1\r\n folded: value", // obs-fold
        "GET / HTTP/1.1\r\nName : value", // space before colon
        "GET / HTTP/1.1\r\nNo colon here",
        "GET / HTTP/1.1\r\nContent-Length: 12abc",
        "GET / HTTP/1.1\r\nContent-Length: -1",
        "GET / HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 6",
        "GET / HTTP/1.1\r\nContent-Length: 5\r\nTransfer-Encoding: chunked", // smuggling
        "GET /a\u{7F}b\tc HTTP/1.1",
        "FOO",
    ])
    func rejectsMalformed(_ text: String) {
        #expect(throws: HTTPParseError.self) { try head(text) }
    }

    @Test func statusesForLimitsAndVersions() {
        #expect(throws: HTTPParseError.unsupportedVersion) { try head("GET / HTTP/2.0") }
        #expect(throws: HTTPParseError.unsupportedTransferEncoding) {
            try head("PUT / HTTP/1.1\r\nTransfer-Encoding: gzip, chunked")
        }
        let many = (0 ... HTTPLimits.maxHeaderCount).map { "X-\($0): y" }.joined(separator: "\r\n")
        #expect(throws: HTTPParseError.tooManyHeaders) { try head("GET / HTTP/1.1\r\n" + many) }
        let big = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: HTTPLimits.maxHeadBytes)
        #expect(throws: HTTPParseError.headTooLarge) { try head(big) }
        #expect(HTTPParseError.headTooLarge.status.code == 431)
        #expect(HTTPParseError.unsupportedVersion.status.code == 505)
    }

    @Test func oversizedHeadOverTheWireGets431AndClose() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let huge = Data(("GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 40000)).utf8)
        let responses = await TestHTTP.exchange([huge], provider: provider)
        #expect(responses.map(\.status) == [431])
        #expect(responses.first?.headers["Connection"] == "close")
    }

    @Test func garbageGets400() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let responses = await TestHTTP.exchange([Data("hello\r\n\r\n".utf8)], provider: provider)
        #expect(responses.map(\.status) == [400])
    }

    @Test func leadingBlankLinesAndKeepAlive() async throws {
        let provider = try await TestHTTP.sampleProvider()
        var both = Data("\r\n".utf8)
        both.append(TestHTTP.request("OPTIONS", "*"))
        both.append(TestHTTP.request("HEAD", "/Vol/docs/a%20b.txt"))
        // Split in odd places, as TCP may deliver it.
        let pieces = stride(from: 0, to: both.count, by: 7).map { both[$0 ..< min($0 + 7, both.count)] }
            .map { Data($0) }
        let responses = await TestHTTP.exchange(pieces, provider: provider)
        #expect(responses.map(\.status) == [200, 200])
        #expect(responses[0].headers["DAV"] == "1, 2")
        #expect(responses[1].headers["Content-Length"] == "11")
    }

    @Test func chunkSizes() throws {
        #expect(try RequestBody.chunkSize("1a;name=value") == 26)
        #expect(try RequestBody.chunkSize("0") == 0)
        #expect(throws: HTTPParseError.self) { try RequestBody.chunkSize("") }
        #expect(throws: HTTPParseError.self) { try RequestBody.chunkSize("xyz") }
        #expect(throws: HTTPParseError.self) { try RequestBody.chunkSize("1000000000000000") } // 16 digits
    }

    @Test func chunkedBodyWithExtensionsAndTrailers() async throws {
        let raw = "5;ext=1\r\nhello\r\n6\r\n world\r\n0\r\nX-Trailer: 1\r\n\r\n"
        let input = HTTPInput(channel: MemoryChannel([Data(raw.utf8)]))
        let body = RequestBody(input: input, framing: .chunked)
        let data = try await body.collect(limit: 100)
        #expect(String(bytes: data, encoding: .utf8) == "hello world")
        #expect(body.isComplete)
    }

    @Test func truncatedBodiesThrow() async {
        let fixed = RequestBody(input: HTTPInput(channel: MemoryChannel([Data("abc".utf8)])), framing: .length(10))
        await #expect(throws: HTTPParseError.truncated) { try await fixed.collect(limit: 100) }
        let chunked = RequestBody(input: HTTPInput(channel: MemoryChannel([Data("5\r\nhel".utf8)])), framing: .chunked)
        await #expect(throws: HTTPParseError.truncated) { try await chunked.collect(limit: 100) }
        let badEnd = RequestBody(
            input: HTTPInput(channel: MemoryChannel([Data("2\r\nhiXX0\r\n\r\n".utf8)])),
            framing: .chunked
        )
        await #expect(throws: HTTPParseError.self) { try await badEnd.collect(limit: 100) }
    }

    @Test func collectLimit() async {
        let body = RequestBody(input: HTTPInput(channel: MemoryChannel([Data(count: 100)])), framing: .length(100))
        await #expect(throws: HTTPParseError.bodyTooLarge) { try await body.collect(limit: 10) }
    }

    @Test func byteRanges() {
        #expect(ByteRangeHeader("bytes=0-4")?.resolve(size: 11) == 0 ..< 5)
        #expect(ByteRangeHeader("bytes=6-")?.resolve(size: 11) == 6 ..< 11)
        #expect(ByteRangeHeader("bytes=-5")?.resolve(size: 11) == 6 ..< 11)
        #expect(ByteRangeHeader("bytes=-50")?.resolve(size: 11) == 0 ..< 11)
        #expect(ByteRangeHeader("bytes=5-100")?.resolve(size: 11) == 5 ..< 11)
        #expect(ByteRangeHeader("bytes=11-")?.resolve(size: 11) == nil)
        #expect(ByteRangeHeader("bytes=-0")?.resolve(size: 11) == nil)
        #expect(ByteRangeHeader("bytes=5-1") == nil)
        #expect(ByteRangeHeader("bytes=0-1,3-4") == nil)
        #expect(ByteRangeHeader("items=0-1") == nil)
        #expect(ByteRangeHeader("bytes=a-b") == nil)
    }

    @Test func httpDateFormat() {
        #expect(HTTPDate.string(from: Date(timeIntervalSince1970: 784_111_777)) == "Sun, 06 Nov 1994 08:49:37 GMT")
    }
}

import Foundation

/// A bidirectional byte stream: a TCP connection in the app, an in-memory pipe in tests.
protocol ByteChannel: Sendable {
    /// The next bytes from the peer, or `nil` once the peer has closed its side.
    func receive() async throws -> Data?
    /// Sends bytes and returns when the system has taken them.
    func send(_ data: Data) async throws
}

/// Buffers what a ``ByteChannel`` delivers and hands it out as request heads, lines and body
/// pieces. One instance per connection, used by one task at a time, so it needs no locking
/// (it is deliberately not `Sendable`).
final class HTTPInput {
    private let channel: any ByteChannel
    private var buffer = Data()
    private var isAtEnd = false

    init(channel: any ByteChannel) {
        self.channel = channel
    }

    /// Reads the next request head. Returns `nil` when the peer closed the connection between requests.
    func readHead() async throws -> HTTPRequestHead? {
        let separator = Data("\r\n\r\n".utf8)
        while true {
            // RFC 9112 §2.2: ignore empty lines before a request line.
            while buffer.starts(with: Data("\r\n".utf8)) {
                buffer.removeFirst(2)
            }
            if let range = buffer.firstRange(of: separator) {
                let head = buffer[buffer.startIndex ..< range.lowerBound]
                let parsed = try HTTPRequestHead.parse(Data(head))
                buffer = Data(buffer[range.upperBound...])
                return parsed
            }
            guard buffer.count <= HTTPLimits.maxHeadBytes else { throw HTTPParseError.headTooLarge }
            guard try await fill() else {
                if buffer.isEmpty {
                    return nil
                }
                throw HTTPParseError.truncated
            }
        }
    }

    /// Reads one CRLF-terminated line (without the CRLF), at most `limit` bytes long.
    func readLine(limit: Int = HTTPLimits.maxLineBytes) async throws -> String {
        let crlf = Data("\r\n".utf8)
        while true {
            if let range = buffer.firstRange(of: crlf) {
                guard range.lowerBound - buffer.startIndex <= limit
                else { throw HTTPParseError.malformed("line too long") }
                let line = String(bytes: buffer[buffer.startIndex ..< range.lowerBound], encoding: .isoLatin1) ?? ""
                buffer = Data(buffer[range.upperBound...])
                return line
            }
            guard buffer.count <= limit else { throw HTTPParseError.malformed("line too long") }
            guard try await fill() else { throw HTTPParseError.truncated }
        }
    }

    /// Up to `maxCount` bytes (at least one), or `nil` at the end of the stream.
    func read(upTo maxCount: Int) async throws -> Data? {
        if buffer.isEmpty, try await !fill() {
            return nil
        }
        let count = min(maxCount, buffer.count)
        let piece = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return piece
    }

    /// Asks the channel for more bytes. Returns `false` at the end of the stream.
    private func fill() async throws -> Bool {
        guard !isAtEnd else { return false }
        while true {
            guard let data = try await channel.receive() else {
                isAtEnd = true
                return false
            }
            if !data.isEmpty {
                buffer.append(data)
                return true
            }
        }
    }
}

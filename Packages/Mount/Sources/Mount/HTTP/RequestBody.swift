import Foundation

/// The body of one request, read piece by piece from the connection. File uploads stream through
/// it into a provider writer, so a large `PUT` never sits in memory.
///
/// Not `Sendable`: it belongs to the task that serves the connection.
final class RequestBody {
    private enum State {
        /// Bytes left of a `Content-Length` body.
        case fixed(remaining: Int64)
        /// Bytes left in the current chunk; 0 means "read the next chunk-size line".
        case chunk(remaining: Int64, isFirst: Bool)
        case done
    }

    private let input: HTTPInput
    private var state: State

    init(input: HTTPInput, framing: BodyFraming) {
        self.input = input
        switch framing {
        case .none: state = .done
        case let .length(length): state = .fixed(remaining: length)
        case .chunked: state = .chunk(remaining: 0, isFirst: true)
        }
    }

    /// Whether the whole body has been read (the connection is then ready for the next request).
    var isComplete: Bool {
        if case .done = state {
            return true
        }
        return false
    }

    /// The next piece of the body, or `nil` after the last one. Throws ``HTTPParseError/truncated``
    /// if the peer closes the connection early: a cut-off upload must never be committed.
    func next() async throws -> Data? {
        switch state {
        case .done:
            nil
        case let .fixed(remaining):
            try await readFixed(remaining)
        case let .chunk(remaining, isFirst):
            try await readChunked(remaining: remaining, isFirst: isFirst)
        }
    }

    /// Reads the rest of the body into memory, refusing more than `limit` bytes.
    func collect(limit: Int) async throws -> Data {
        var data = Data()
        while let piece = try await next() {
            data.append(piece)
            guard data.count <= limit else { throw HTTPParseError.bodyTooLarge }
        }
        return data
    }

    /// Reads and discards up to `limit` bytes so the connection can serve another request.
    /// Returns whether the body ended within the limit.
    func drain(limit: Int = HTTPLimits.maxDrainBytes) async -> Bool {
        var total = 0
        do {
            while total <= limit, let piece = try await next() {
                total += piece.count
            }
        } catch {
            return false
        }
        return isComplete
    }

    private func readFixed(_ remaining: Int64) async throws -> Data? {
        guard let piece = try await input.read(upTo: Int(min(remaining, Int64(HTTPLimits.receiveSize)))) else {
            throw HTTPParseError.truncated
        }
        let left = remaining - Int64(piece.count)
        state = left == 0 ? .done : .fixed(remaining: left)
        return piece
    }

    private func readChunked(remaining: Int64, isFirst: Bool) async throws -> Data? {
        var left = remaining
        if left == 0 {
            if !isFirst {
                // Each chunk's data ends with CRLF.
                guard try await input.readLine(limit: 2).isEmpty else { throw HTTPParseError.malformed("chunk end") }
            }
            left = try await Self.chunkSize(input.readLine())
            if left == 0 {
                try await readTrailers()
                state = .done
                return nil
            }
        }
        guard let piece = try await input.read(upTo: Int(min(left, Int64(HTTPLimits.receiveSize)))) else {
            throw HTTPParseError.truncated
        }
        state = .chunk(remaining: left - Int64(piece.count), isFirst: false)
        return piece
    }

    private func readTrailers() async throws {
        var count = 0
        while try await !input.readLine().isEmpty {
            count += 1
            guard count <= HTTPLimits.maxTrailerCount else { throw HTTPParseError.tooManyHeaders }
        }
    }

    /// Parses `1a3f;ext=1` → 0x1a3f. Extensions are ignored; at most 15 hex digits, so it fits Int64.
    static func chunkSize(_ line: String) throws(HTTPParseError) -> Int64 {
        let hex = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .trimmingCharacters(in: [" ", "\t"])
        guard !hex.isEmpty, hex.count <= 15, hex.allSatisfy(\.isHexDigit), let size = Int64(hex, radix: 16) else {
            throw .malformed("chunk size")
        }
        return size
    }
}

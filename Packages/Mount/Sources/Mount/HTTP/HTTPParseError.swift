/// Why a request could not be read. Each case maps to the status the server answers with before
/// it closes the connection.
enum HTTPParseError: Error, Equatable, Sendable {
    /// Malformed request line, header or chunk framing.
    case malformed(String)
    /// The request line plus headers exceed ``HTTPLimits/maxHeadBytes``.
    case headTooLarge
    /// More than ``HTTPLimits/maxHeaderCount`` header fields.
    case tooManyHeaders
    /// A body that must be held in memory (XML) is larger than allowed.
    case bodyTooLarge
    /// Not HTTP/1.0 or HTTP/1.1.
    case unsupportedVersion
    /// A transfer coding other than `chunked`.
    case unsupportedTransferEncoding
    /// The peer closed the connection in the middle of a request.
    case truncated

    /// The status sent back for this error.
    var status: HTTPStatus {
        switch self {
        case .malformed, .truncated: .badRequest
        case .headTooLarge, .tooManyHeaders: .headerFieldsTooLarge
        case .bodyTooLarge: .contentTooLarge
        case .unsupportedVersion: .versionNotSupported
        case .unsupportedTransferEncoding: .notImplemented
        }
    }
}

/// Hard limits that keep a misbehaving client from making the server buffer without bound.
/// File bodies are never buffered: they stream into the provider's writer.
enum HTTPLimits {
    /// Request line plus all headers.
    static let maxHeadBytes = 16 * 1024
    /// Header fields per request.
    static let maxHeaderCount = 100
    /// One chunk-size line or trailer line of a chunked body.
    static let maxLineBytes = 4 * 1024
    /// Trailer fields after the last chunk.
    static let maxTrailerCount = 32
    /// XML request bodies (PROPFIND, PROPPATCH, LOCK), which are parsed in memory.
    static let maxXMLBody = 256 * 1024
    /// How much of an unread body the server reads and discards to keep a connection open.
    static let maxDrainBytes = 64 * 1024
    /// Bytes requested from the socket at a time.
    static let receiveSize = 64 * 1024
}

/// The HTTP and WebDAV status codes this server sends.
struct HTTPStatus: Equatable, Sendable {
    /// The numeric code.
    let code: Int
    /// The reason phrase.
    let reason: String

    static let `continue` = HTTPStatus(code: 100, reason: "Continue")
    static let okay = HTTPStatus(code: 200, reason: "OK")
    static let created = HTTPStatus(code: 201, reason: "Created")
    static let noContent = HTTPStatus(code: 204, reason: "No Content")
    static let partialContent = HTTPStatus(code: 206, reason: "Partial Content")
    static let multiStatus = HTTPStatus(code: 207, reason: "Multi-Status")
    static let badRequest = HTTPStatus(code: 400, reason: "Bad Request")
    static let unauthorized = HTTPStatus(code: 401, reason: "Unauthorized")
    static let forbidden = HTTPStatus(code: 403, reason: "Forbidden")
    static let notFound = HTTPStatus(code: 404, reason: "Not Found")
    static let methodNotAllowed = HTTPStatus(code: 405, reason: "Method Not Allowed")
    static let conflict = HTTPStatus(code: 409, reason: "Conflict")
    static let preconditionFailed = HTTPStatus(code: 412, reason: "Precondition Failed")
    static let contentTooLarge = HTTPStatus(code: 413, reason: "Content Too Large")
    static let unsupportedMediaType = HTTPStatus(code: 415, reason: "Unsupported Media Type")
    static let rangeNotSatisfiable = HTTPStatus(code: 416, reason: "Range Not Satisfiable")
    static let misdirected = HTTPStatus(code: 421, reason: "Misdirected Request")
    static let headerFieldsTooLarge = HTTPStatus(code: 431, reason: "Request Header Fields Too Large")
    static let internalError = HTTPStatus(code: 500, reason: "Internal Server Error")
    static let notImplemented = HTTPStatus(code: 501, reason: "Not Implemented")
    static let badGateway = HTTPStatus(code: 502, reason: "Bad Gateway")
    static let serviceUnavailable = HTTPStatus(code: 503, reason: "Service Unavailable")
    static let versionNotSupported = HTTPStatus(code: 505, reason: "HTTP Version Not Supported")
    static let insufficientStorage = HTTPStatus(code: 507, reason: "Insufficient Storage")

    /// `HTTP/1.1 200 OK`, as used in a status line and in multistatus `<D:status>`.
    var line: String {
        "HTTP/1.1 \(code) \(reason)"
    }
}

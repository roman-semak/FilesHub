import Foundation

/// A response to send: status, headers and a body that is either in memory or streamed.
struct HTTPResponse: Sendable {
    /// What follows the headers.
    enum Body: Sendable {
        /// Nothing (or, for `HEAD`, nothing even though `Content-Length` is set).
        case none
        /// A small body held in memory.
        case data(Data)
        /// A streamed body. With a `length` it is sent with `Content-Length`; without one it is
        /// sent chunked. A stream that fails or ends early makes the server close the connection,
        /// so the client sees a truncated response instead of wrong data.
        case stream(AsyncThrowingStream<Data, Error>, length: Int64?)
    }

    var status: HTTPStatus
    var headers: HTTPHeaders
    var body: Body

    init(_ status: HTTPStatus, headers: HTTPHeaders = HTTPHeaders(), body: Body = .none) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// A response with an XML body (`application/xml; charset="utf-8"`).
    static func xml(_ status: HTTPStatus, _ xml: String, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        var headers = headers
        headers.set("Content-Type", "application/xml; charset=\"utf-8\"")
        return HTTPResponse(status, headers: headers, body: .data(Data(xml.utf8)))
    }

    /// A response without a body (201 Created, 204 No Content…).
    static func empty(_ status: HTTPStatus, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        HTTPResponse(status, headers: headers)
    }

    /// A plain-text error response. Its text is fixed per status: no paths or names, so it can't
    /// leak anything into a client log.
    static func error(_ status: HTTPStatus, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        var headers = headers
        headers.set("Content-Type", "text/plain; charset=utf-8")
        return HTTPResponse(status, headers: headers, body: .data(Data("\(status.code) \(status.reason)\n".utf8)))
    }

    /// The status line and headers, ending with the blank line. Adds `Content-Length` or
    /// `Transfer-Encoding: chunked` from the body unless the caller already set one.
    func head(keepAlive: Bool) -> Data {
        var headers = headers
        switch body {
        case .none:
            if headers["Content-Length"] == nil {
                headers.set("Content-Length", "0")
            }
        case let .data(data):
            headers.set("Content-Length", String(data.count))
        case let .stream(_, length):
            if let length {
                headers.set("Content-Length", String(length))
            } else {
                headers.set("Transfer-Encoding", "chunked")
            }
        }
        headers.set("Connection", keepAlive ? "keep-alive" : "close")
        headers.set("Date", HTTPDate.string(from: Date()))
        headers.set("Server", "DualPane")
        var text = status.line + "\r\n"
        for field in headers {
            text += "\(field.name): \(field.value)\r\n"
        }
        text += "\r\n"
        return Data(text.utf8)
    }
}

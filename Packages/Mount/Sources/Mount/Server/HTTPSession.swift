import Foundation

/// Serves the requests of one connection in order (HTTP/1.1 keep-alive, no pipelining overlap):
/// read a head, check the host and credentials, let the handler answer, write the response.
///
/// Network-free: it talks to a ``ByteChannel``, so tests run it over an in-memory pipe.
struct HTTPSession: Sendable {
    let channel: any ByteChannel
    let handler: DAVHandler
    let authenticator: RequestAuthenticator
    /// `Host` values accepted (`127.0.0.1:<port>`, `localhost:<port>`). A request naming another
    /// host came through DNS rebinding or a proxy, not from the system's WebDAV client. Empty: any.
    let allowedHosts: Set<String>

    /// Serves requests until the peer closes, an error occurs or a response ends the connection.
    func run() async {
        let input = HTTPInput(channel: channel)
        while !Task.isCancelled {
            do {
                guard let head = try await input.readHead(), try await serve(head, input: input) else { return }
            } catch let error as HTTPParseError {
                // Malformed or oversized: answer once, then close (the stream position is unknown).
                _ = try? await send(.error(error.status), keepAlive: false, isHead: false)
                return
            } catch {
                return
            }
        }
    }

    /// Serves one request. Returns whether the connection can carry another one.
    private func serve(_ head: HTTPRequestHead, input: HTTPInput) async throws -> Bool {
        let body = RequestBody(input: input, framing: head.framing)
        if let refusal = precheck(head) {
            // The body was never read; drain a small one, else close the connection.
            var reusable = false
            if !head.expectsContinue, head.keepAlive {
                reusable = await body.drain()
            }
            try await send(refusal, keepAlive: reusable, isHead: head.method == "HEAD")
            return reusable
        }
        if head.expectsContinue {
            try await channel.send(Data((HTTPStatus.continue.line + "\r\n\r\n").utf8))
        }
        let response = await handler.handle(head, body: body)
        // A body the handler didn't consume (an early error) is drained, or the connection closes.
        var reusable = head.keepAlive && body.isComplete
        if head.keepAlive, !body.isComplete {
            reusable = await body.drain()
        }
        let complete = try await send(response, keepAlive: reusable, isHead: head.method == "HEAD")
        return complete && reusable
    }

    /// The response that refuses `head` before the handler sees it, or `nil` to go ahead.
    private func precheck(_ head: HTTPRequestHead) -> HTTPResponse? {
        if !allowedHosts.isEmpty, !allowedHosts.contains(head.headers["Host"]?.lowercased() ?? "") {
            return .error(.misdirected)
        }
        guard authenticator.isAuthorized(method: head.method, authorization: head.headers["Authorization"]) else {
            var headers = HTTPHeaders()
            for challenge in authenticator.challenges {
                headers.add("WWW-Authenticate", challenge)
            }
            return .error(.unauthorized, headers: headers)
        }
        return nil
    }

    /// Writes a response. Returns `false` if its body stream failed or ended early: the client then
    /// sees a cut-off response and the connection must close.
    @discardableResult
    private func send(_ response: HTTPResponse, keepAlive: Bool, isHead: Bool) async throws -> Bool {
        try await channel.send(response.head(keepAlive: keepAlive))
        guard !isHead else { return true }
        switch response.body {
        case .none:
            return true
        case let .data(data):
            if !data.isEmpty {
                try await channel.send(data)
            }
            return true
        case let .stream(stream, length):
            return try await sendStream(stream, length: length)
        }
    }

    private func sendStream(_ stream: AsyncThrowingStream<Data, Error>, length: Int64?) async throws -> Bool {
        var sent: Int64 = 0
        do {
            for try await chunk in stream where !chunk.isEmpty {
                sent += Int64(chunk.count)
                if let length {
                    guard sent <= length else { return false }
                    try await channel.send(chunk)
                } else {
                    var framed = Data((String(chunk.count, radix: 16) + "\r\n").utf8)
                    framed.append(chunk)
                    framed.append(Data("\r\n".utf8))
                    try await channel.send(framed)
                }
            }
        } catch {
            DAVHandler.logger.info("A response body failed mid-way; closing the connection")
            return false
        }
        if let length {
            return sent == length
        }
        try await channel.send(Data("0\r\n\r\n".utf8))
        return true
    }
}

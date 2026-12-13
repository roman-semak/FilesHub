import Foundation

/// Header fields (or secret values) by name.
typealias PluginHeaders = [String: String]

extension PluginFetcher {
    /// Methods a script may use.
    static let methods: Set<String> = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]
    /// Headers a script may not set: the transport's own, cookies, proxies and connection control.
    static let forbiddenHeaders: Set<String> = [
        "host", "content-length", "cookie", "cookie2", "connection", "keep-alive", "proxy-authorization",
        "proxy-connection", "te", "trailer", "transfer-encoding", "upgrade", "via", "expect",
    ]
    static let maxHeaders = 64
    static let maxHeaderValueLength = 8192

    static func method(_ text: String) throws(PluginNetworkError) -> String {
        let method = text.uppercased()
        guard methods.contains(method) else { throw .invalidRequest("method \(text.prefix(16))") }
        return method
    }

    static func checkHeaders(_ headers: [String: String]) throws(PluginNetworkError) {
        guard headers.count <= maxHeaders else { throw .invalidRequest("too many headers") }
        for (name, value) in headers {
            let lowered = name.lowercased()
            guard isToken(name), !forbiddenHeaders.contains(lowered), !lowered.hasPrefix("proxy-") else {
                throw .invalidRequest("header \(name.prefix(64))")
            }
            guard value.utf8.count <= maxHeaderValueLength, !hasLineBreak(value) else {
                throw .invalidRequest("value of \(name.prefix(64))")
            }
        }
    }

    /// RFC 9110 `token` characters.
    private static func isToken(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a" ... "z", "A" ... "Z", "0" ... "9": true
            default: "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
            }
        }
    }

    static func hasLineBreak(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0 == "\0" }
    }

    /// A request's headers and body with their `{{secret:<id>}}` placeholders, filled in per hop.
    struct Template {
        /// `{{secret:<id>}}`. Ids follow the manifest's id rules.
        nonisolated(unsafe) static let placeholder = /\{\{secret:([A-Za-z0-9_-]{1,64})\}\}/
        static let marker = "{{secret:"

        /// Secret ids used anywhere in the headers or a text body.
        let secretIDs: Set<String>
        /// The body before filling in.
        let body: PluginFetchRequest.Body?

        init(_ request: PluginFetchRequest, declared: Set<String>, limit: Int) throws(PluginNetworkError) {
            // URLs end up in server logs, `Referer` and redirect targets: never put secrets there.
            guard !request.url.contains(Self.marker) else { throw .secretInURL }
            var texts = Array(request.headers.values)
            switch request.body {
            case let .text(text):
                guard text.utf8.count <= limit else { throw .requestTooLarge(limit) }
                texts.append(text)
            case let .bytes(data):
                guard data.count <= limit else { throw .requestTooLarge(limit) }
            case nil:
                break
            }
            var ids = Set<String>()
            for text in texts {
                let found = text.matches(of: Self.placeholder).map { String($0.output.1) }
                // A marker that isn't a valid placeholder is a mistake; refuse it rather than send it.
                guard text.components(separatedBy: Self.marker).count - 1 == found.count else {
                    throw .invalidRequest("malformed secret placeholder")
                }
                for id in found {
                    guard declared.contains(id) else { throw .undeclaredSecret(id) }
                    ids.insert(id)
                }
            }
            secretIDs = ids
            body = request.body
        }

        func fill(_ headers: PluginHeaders, with values: PluginHeaders) throws(PluginNetworkError) -> PluginHeaders {
            var result: [String: String] = [:]
            for (name, value) in headers {
                let filled = fill(value, with: values)
                // A secret with a line break would let it inject further headers.
                guard !PluginFetcher.hasLineBreak(filled) else { throw .invalidRequest("value of \(name.prefix(64))") }
                result[name] = filled
            }
            return result
        }

        func fill(_ body: PluginFetchRequest.Body?, with values: [String: String]) -> Data? {
            switch body {
            case let .text(text): Data(fill(text, with: values).utf8)
            case let .bytes(data): data
            case nil: nil
            }
        }

        private func fill(_ text: String, with values: [String: String]) -> String {
            guard text.contains(Self.marker) else { return text }
            return text.replacing(Self.placeholder) { match in values[String(match.output.1)] ?? "" }
        }
    }
}

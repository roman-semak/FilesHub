import Foundation

/// One `<response>` of a PROPFIND answer.
struct PropfindEntry: Equatable, Sendable {
    /// The `href`, percent-decoded, split into path components (no empty ones).
    var components: [String]
    var isCollection: Bool
    var size: Int64?
    var modified: Date?
    var created: Date?
}

/// Parses a `207 Multi-Status` PROPFIND body (RFC 4918). Only properties in a `propstat` with a
/// 2xx status count; servers list the ones they don't have under `404`.
///
/// Servers differ: Apache and nginx send absolute paths, some send full URLs, Nextcloud adds its
/// own namespaces, IIS uses other prefixes than `D:`. Elements are matched by local name in the
/// `DAV:` namespace, so prefixes don't matter.
final class PropfindParser: NSObject, XMLParserDelegate {
    private var entries: [PropfindEntry] = []
    private var text = ""
    private var href: String?
    private var propstatProps = PropfindEntry(components: [], isCollection: false)
    private var responseProps = PropfindEntry(components: [], isCollection: false)
    private var propstatOK = true
    private var inResourceType = false
    private let base: URL

    private init(base: URL) {
        self.base = base
    }

    /// Entries of `data`, or `nil` if it isn't a well-formed multistatus document.
    /// `base` resolves relative hrefs.
    static func parse(_ data: Data, base: URL) -> [PropfindEntry]? {
        let delegate = PropfindParser(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        // A server's XML must not make us fetch anything (XXE).
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        return parser.parse() ? delegate.entries : nil
    }

    func parser(
        _: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName _: String?, attributes _: [String: String] = [:]
    ) {
        text = ""
        guard namespaceURI == "DAV:" else { return }
        switch element {
        case "response":
            href = nil
            responseProps = PropfindEntry(components: [], isCollection: false)
        case "propstat":
            propstatProps = PropfindEntry(components: [], isCollection: false)
            propstatOK = true
        case "resourcetype":
            inResourceType = true
        case "collection" where inResourceType:
            propstatProps.isCollection = true
        default:
            break
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName _: String?) {
        guard namespaceURI == "DAV:" else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element {
        case "href" where href == nil:
            href = value
        case "status":
            // "HTTP/1.1 200 OK"; the response-level status (no propstat) is ignored.
            let code = value.split(separator: " ").dropFirst().first.flatMap { Int($0) }
            propstatOK = code.map { (200 ..< 300).contains($0) } ?? true
        case "resourcetype":
            inResourceType = false
        case "getcontentlength":
            propstatProps.size = Int64(value)
        case "getlastmodified":
            propstatProps.modified = Self.httpDate(value)
        case "creationdate":
            propstatProps.created = Self.isoDate(value)
        case "propstat" where propstatOK:
            mergePropstat()
        case "response":
            finishResponse()
        default:
            break
        }
        text = ""
    }

    private func mergePropstat() {
        responseProps.isCollection = responseProps.isCollection || propstatProps.isCollection
        responseProps.size = propstatProps.size ?? responseProps.size
        responseProps.modified = propstatProps.modified ?? responseProps.modified
        responseProps.created = propstatProps.created ?? responseProps.created
    }

    private func finishResponse() {
        guard let href, let components = Self.components(of: href, base: base) else { return }
        var entry = responseProps
        entry.components = components
        entries.append(entry)
    }

    /// Path components of an href (absolute path or full URL), percent-decoded.
    static func components(of href: String, base: URL) -> [String]? {
        guard let url = URL(string: href, relativeTo: base) else { return nil }
        return url.absoluteURL.path(percentEncoded: false).split(separator: "/").map(String.init)
    }

    /// RFC 1123 (`Sat, 05 Dec 2026 18:00:00 GMT`), what `getlastmodified` should be.
    static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }

    /// ISO 8601, with or without fractional seconds (what `creationdate` should be).
    static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

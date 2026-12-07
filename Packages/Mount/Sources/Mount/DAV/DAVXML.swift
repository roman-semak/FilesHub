import Core
import Foundation

/// Builds the XML bodies the server sends (RFC 4918 multistatus, lock discovery).
enum DAVXML {
    static let header = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
    static let multistatusOpen = header + "<D:multistatus xmlns:D=\"DAV:\">\n"
    static let multistatusClose = "</D:multistatus>\n"

    /// Free space reported for the volume root. Providers can't tell it, and Finder refuses to
    /// copy onto a volume that reports none, so a large fixed value is advertised (ADR 0017).
    static let advertisedFreeBytes: Int64 = 1 << 40

    /// Escapes text for element content and attribute values.
    static func escape(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default:
                // XML 1.0 can't carry most control characters, even escaped; names with them are
                // still reachable through their (percent-encoded) href.
                if scalar.value < 0x20, scalar != "\t", scalar != "\n", scalar != "\r" {
                    result += "\u{FFFD}"
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    /// One `<D:response>` with the live properties of `item`.
    static func response(for item: FileItem, href: String, isRoot: Bool = false) -> String {
        let isCollection = item.kind == .directory
        var props = "<D:displayname>\(escape(item.path.isRoot ? "/" : item.name))</D:displayname>"
        props += isCollection ? "<D:resourcetype><D:collection/></D:resourcetype>" : "<D:resourcetype/>"
        if !isCollection {
            props += "<D:getcontentlength>\(item.size ?? 0)</D:getcontentlength>"
            props += "<D:getcontenttype>application/octet-stream</D:getcontenttype>"
        }
        if let modified = item.modified ?? item.created {
            props += "<D:getlastmodified>\(HTTPDate.string(from: modified))</D:getlastmodified>"
        }
        if let created = item.created {
            props += "<D:creationdate>\(HTTPDate.iso8601(created))</D:creationdate>"
        }
        if let tag = etag(for: item) {
            props += "<D:getetag>\(escape(tag))</D:getetag>"
        }
        props += supportedLock
        if isRoot {
            props += "<D:quota-available-bytes>\(advertisedFreeBytes)</D:quota-available-bytes>"
            props += "<D:quota-used-bytes>0</D:quota-used-bytes>"
        }
        return "<D:response><D:href>\(escape(href))</D:href><D:propstat><D:prop>\(props)</D:prop>"
            + "<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>\n"
    }

    /// A weak entity tag from size and modification date, so clients notice changed files.
    static func etag(for item: FileItem) -> String? {
        guard item.kind != .directory, let modified = item.modified else { return nil }
        return "W/\"\(item.size ?? 0)-\(Int64(modified.timeIntervalSince1970 * 1000))\""
    }

    /// One `<D:response>` that reports `status` for `href` (used by PROPPATCH and errors).
    static func propstat(href: String, properties: [(namespace: String, name: String)], status: HTTPStatus) -> String {
        var props = ""
        for (index, property) in properties.enumerated() {
            props += "<P\(index):\(property.name) xmlns:P\(index)=\"\(escape(property.namespace))\"/>"
        }
        return multistatusOpen
            + "<D:response><D:href>\(escape(href))</D:href><D:propstat><D:prop>\(props)</D:prop>"
            + "<D:status>\(status.line)</D:status></D:propstat></D:response>\n"
            + multistatusClose
    }

    /// The body of a successful `LOCK`.
    static func lockDiscovery(token: String, href: String, timeout: Int, depthInfinity: Bool) -> String {
        header + "<D:prop xmlns:D=\"DAV:\"><D:lockdiscovery><D:activelock>"
            + "<D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope>"
            + "<D:depth>\(depthInfinity ? "infinity" : "0")</D:depth>"
            + "<D:timeout>Second-\(timeout)</D:timeout>"
            + "<D:locktoken><D:href>\(escape(token))</D:href></D:locktoken>"
            + "<D:lockroot><D:href>\(escape(href))</D:href></D:lockroot>"
            + "</D:activelock></D:lockdiscovery></D:prop>\n"
    }

    /// The `DAV:error` body for a refused `Depth: infinity` PROPFIND.
    static let finiteDepthError = header
        + "<D:error xmlns:D=\"DAV:\"><D:propfind-finite-depth/></D:error>\n"

    private static let supportedLock = "<D:supportedlock><D:lockentry><D:lockscope><D:exclusive/></D:lockscope>"
        + "<D:locktype><D:write/></D:locktype></D:lockentry></D:supportedlock>"
}

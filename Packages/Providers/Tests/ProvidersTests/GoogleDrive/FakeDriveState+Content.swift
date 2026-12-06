import ConnectionsTestSupport
import Foundation
@testable import Providers

/// Downloads, exports and resumable uploads of ``FakeDriveState``.
extension FakeDriveState {
    func media(_ id: String, range: String?) -> StubResponse {
        guard let item = items[id], !item.trashed else { return Self.notFound(id) }
        guard !item.mimeType.hasPrefix(GoogleDriveAPI.workspacePrefix) else {
            return Self.error(403, "fileNotDownloadable", "Only files with binary content can be downloaded")
        }
        return Self.ranged(item.data, range)
    }

    /// `revisions.get?alt=media`: the content of one kept revision; `404` once it is pruned.
    func revisionMedia(_ id: String, _ revision: String, range: String?) -> StubResponse {
        guard let item = items[id], !item.trashed, let data = item.revisions[revision] else {
            return Self.error(404, "revisionNotFound", "Revision not found: \(revision).")
        }
        return Self.ranged(data, range)
    }

    /// `data`, or the part of it a `Range` header asks for (`206`).
    static func ranged(_ data: Data, _ range: String?) -> StubResponse {
        guard let range, let bounds = bytes(range), bounds.lowerBound < data.count else {
            return range == nil ? StubResponse(status: 200, data: data) : StubResponse(status: 416)
        }
        return StubResponse(
            status: 206,
            data: data.subdata(in: bounds.lowerBound ..< min(bounds.upperBound, data.count))
        )
    }

    /// Workspace files keep their "exported" bytes in `data`.
    func export(_ id: String, as mimeType: String) -> StubResponse {
        guard let item = items[id], !item.trashed else { return Self.notFound(id) }
        guard GoogleDriveExport(rawValue: item.mimeType)?.exportMimeType == mimeType else {
            return Self.error(400, "badRequest", "Export only supports Docs Editors files in matching formats")
        }
        return StubResponse(status: 200, data: item.data)
    }

    /// `bytes=a-b` as `a ..< b + 1`.
    static func bytes(_ header: String) -> Range<Int>? {
        let parts = header.replacingOccurrences(of: "bytes=", with: "").split(separator: "-")
        guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]), end >= start else { return nil }
        return start ..< end + 1
    }

    // MARK: Resumable uploads

    mutating func startUpload(replacing id: String?, _ args: [String: Any]) -> StubResponse {
        let modified = (args["modifiedTime"] as? String).flatMap { try? GoogleDriveAPI.decoder.decode(
            Date.self, from: Data("\"\($0)\"".utf8)
        ) }
        var session = Session(modified: modified)
        if let id {
            guard exists(id) else { return Self.notFound(id) }
            session.replacing = id
        } else {
            session.name = args["name"] as? String ?? "Untitled"
            session.parents = args["parents"] as? [String] ?? ["root"]
            guard session.parents?.allSatisfy(exists) == true else { return Self.notFound("parent") }
        }
        counter += 1
        let key = "s\(counter)"
        sessions[key] = session
        return StubResponse(status: 200, headers: ["Location": "https://\(host)/upload/session/\(key)"])
    }

    /// `bytes a-b/*`, `bytes a-b/total` or `bytes */total`.
    static func contentRange(_ header: String) -> (start: Int?, total: Int?)? {
        let text = header.replacingOccurrences(of: "bytes ", with: "")
        let halves = text.split(separator: "/").map(String.init)
        guard halves.count == 2 else { return nil }
        let start = halves[0] == "*" ? nil : halves[0].split(separator: "-").first.flatMap { Int($0) }
        return (start, Int(halves[1]))
    }

    mutating func chunk(_ key: String, range header: String, _ body: Data) -> StubResponse {
        contentRanges.append(header)
        guard var session = sessions[key] else { return Self.notFound(key) }
        guard let (start, total) = Self.contentRange(header), (start ?? session.data.count) == session.data.count
        else {
            return Self.error(400, "badContentRange", "Bad Content-Range \(header)")
        }
        let kept = partialChunk.map { body.prefix($0) } ?? body[...]
        partialChunk = nil
        session.data.append(contentsOf: kept)
        sessions[key] = session
        guard let total, session.data.count == total else {
            let headers = session.data.isEmpty ? [:] : ["Range": "bytes=0-\(session.data.count - 1)"]
            return StubResponse(status: 308, headers: headers)
        }
        sessions[key] = nil
        return finish(session)
    }

    private mutating func finish(_ session: Session) -> StubResponse {
        if let id = session.replacing {
            guard var item = items[id] else { return Self.notFound(id) }
            item.modified = session.modified ?? .now
            items[id] = item
            setContent(id, session.data)
            return items[id].map { Self.json(describe($0)) } ?? Self.notFound(id)
        }
        let id = insert(
            name: session.name ?? "Untitled", mimeType: "application/octet-stream",
            parent: session.parents?.first ?? "root", data: session.data, modified: session.modified
        )
        return items[id].map { Self.json(describe($0)) } ?? Self.notFound(id)
    }

    mutating func cancelUpload(_ key: String) -> StubResponse {
        sessions[key] = nil
        return StubResponse(status: 499)
    }
}

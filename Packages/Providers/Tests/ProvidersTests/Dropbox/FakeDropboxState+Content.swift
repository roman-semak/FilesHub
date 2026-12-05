import ConnectionsTestSupport
import Foundation
@testable import Providers

/// Uploads, upload sessions and downloads of ``FakeDropboxState``.
extension FakeDropboxState {
    mutating func commit(_ info: [String: Any], data: Data) -> StubResponse {
        let path = info["path"] as? String ?? ""
        let mode = (info["mode"] as? [String: Any])?[".tag"] as? String ?? "add"
        if let existing = entries[path.lowercased()] {
            if existing.isFolder {
                return Self.error("path/conflict/folder/..")
            }
            if mode == "add" {
                return Self.error("path/conflict/file/..")
            }
        }
        let modified = (info["client_modified"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
        store(path, data: data, modified: modified)
        return entries[path.lowercased()].map { Self.json(describe($0)) } ?? Self.error("other/")
    }

    static func hashMatches(_ args: [String: Any], _ body: Data) -> Bool {
        (args["content_hash"] as? String).map { $0 == DropboxContentHasher.hash(body) } ?? true
    }

    mutating func upload(_ args: [String: Any], body: Data) -> StubResponse {
        guard Self.hashMatches(args, body) else { return Self.error("content_hash_mismatch/") }
        return commit(args, data: body)
    }

    mutating func startSession(_ args: [String: Any], body: Data) -> StubResponse {
        guard Self.hashMatches(args, body) else { return Self.error("content_hash_mismatch/") }
        counter += 1
        let id = "session-\(counter)"
        sessions[id] = body
        return Self.json(["session_id": id])
    }

    /// Checks the cursor of an append or finish; returns the session id or an error.
    func session(_ args: [String: Any]) -> Result<String, StubResponseError> {
        let cursor = args["cursor"] as? [String: Any] ?? [:]
        guard let id = cursor["session_id"] as? String, let stored = sessions[id] else {
            return .failure(StubResponseError(Self.error("lookup_failed/not_found/")))
        }
        guard cursor["offset"] as? Int == stored.count else {
            return .failure(StubResponseError(Self.error("lookup_failed/incorrect_offset/")))
        }
        return .success(id)
    }

    mutating func append(_ args: [String: Any], body: Data) -> StubResponse {
        guard Self.hashMatches(args, body) else { return Self.error("content_hash_mismatch/") }
        switch session(args) {
        case let .failure(error): return error.response
        case let .success(id):
            sessions[id]?.append(body)
            return StubResponse(status: 200, body: "null")
        }
    }

    mutating func finish(_ args: [String: Any], body: Data) -> StubResponse {
        guard Self.hashMatches(args, body) else { return Self.error("content_hash_mismatch/") }
        switch session(args) {
        case let .failure(error): return error.response
        case let .success(id):
            let data = (sessions.removeValue(forKey: id) ?? Data()) + body
            return commit(args["commit"] as? [String: Any] ?? [:], data: data)
        }
    }

    func download(_ path: String, range: String?) -> StubResponse {
        let data: Data
        if path.hasPrefix("rev:") {
            guard let stored = revisions[String(path.dropFirst(4))] else { return Self.error("path/not_found/..") }
            data = stored
        } else {
            guard let entry = entries[path.lowercased()] else { return Self.error("path/not_found/..") }
            guard !entry.isFolder else { return Self.error("path/not_file/..") }
            data = entry.data
        }
        guard let range, let bounds = Self.bytes(range), bounds.lowerBound < data.count else {
            return range == nil ? StubResponse(status: 200, data: data) : StubResponse(status: 416)
        }
        let slice = data.subdata(in: bounds.lowerBound ..< min(bounds.upperBound, data.count))
        return StubResponse(status: 206, data: slice)
    }

    /// `bytes=a-b` as `a ..< b + 1`.
    static func bytes(_ header: String) -> Range<Int>? {
        let parts = header.replacingOccurrences(of: "bytes=", with: "").split(separator: "-")
        guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]), end >= start else { return nil }
        return start ..< end + 1
    }
}

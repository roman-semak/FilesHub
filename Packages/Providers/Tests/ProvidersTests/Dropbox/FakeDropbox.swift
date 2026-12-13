import ConnectionsTestSupport
import Foundation
import os
@testable import Providers

/// An in-memory Dropbox behind ``StubHTTP``: the API v2 calls the provider uses, with Dropbox's
/// behaviour where it matters (case-insensitive paths, parents created on demand, `409` error
/// summaries, upload sessions with offsets, `content_hash` checks, ranged and `rev:` downloads).
final class FakeDropbox: Sendable {
    let stub: StubHTTP
    private let state: OSAllocatedUnfairLock<FakeDropboxState>

    init() {
        let state = OSAllocatedUnfairLock(initialState: FakeDropboxState())
        self.state = state
        stub = StubHTTP { request, body in
            state.withLock { $0.handle(request, body: body) }
        }
    }

    var endpoints: DropboxEndpoints {
        DropboxEndpoints(api: stub.url("/2/"), content: stub.url("/2/"))
    }

    /// Answers the next calls to `route` (e.g. `files/upload`) with `responses` instead.
    func failNext(_ route: String, _ responses: StubResponse...) {
        state.withLock { $0.faults["/2/\(route)", default: []].append(contentsOf: responses) }
    }

    /// Runs `changes` after the next calls of `route`, one each. A change that returns a response
    /// replaces the real answer: the call happened, its reply got lost.
    func afterNext(_ route: String, _ changes: (@Sendable () -> StubResponse?)...) {
        state.withLock { $0.afterCalls["/2/\(route)", default: []].append(contentsOf: changes) }
    }

    /// Makes the current access token invalid, as if it expired early.
    func revokeAccessToken() {
        state.withLock { $0.validToken = nil }
    }

    /// Reports a wrong `content_hash` for uploaded files.
    func tamperWithHashes() {
        state.withLock { $0.tamperHashes = true }
    }

    /// Routes called so far (`/2/files/list_folder`, `/oauth2/token`…), faults included.
    var calls: [String] {
        state.withLock { $0.calls }
    }

    /// The `Dropbox-API-Arg` headers sent so far, as sent.
    var contentArguments: [String] {
        state.withLock { $0.contentArguments }
    }

    /// The content of the file at `path`, looked up the Dropbox way (ignoring case).
    func content(_ path: String) -> Data? {
        state.withLock { $0.entries[path.lowercased()].flatMap { $0.isFolder ? nil : $0.data } }
    }

    /// Whether anything is at `path`.
    func exists(_ path: String) -> Bool {
        state.withLock { $0.entries[path.lowercased()] != nil }
    }

    /// The name of the item at `path` as stored (its case).
    func storedName(_ path: String) -> String? {
        state.withLock { $0.entries[path.lowercased()]?.display.split(separator: "/").last.map(String.init) }
    }

    /// Puts a file there directly, bypassing the API (a change made by another device).
    func put(_ path: String, _ data: Data) {
        state.withLock { $0.store(path, data: data, modified: nil) }
    }
}

/// The fake's files and bookkeeping. Keys are lowercased paths; the root is `""`.
struct FakeDropboxState {
    struct Entry {
        var display: String
        var isFolder: Bool
        var data = Data()
        var rev = ""
        var modified: Date?
    }

    var entries: [String: Entry] = [:]
    var revisions: [String: Data] = [:]
    var sessions: [String: Data] = [:]
    var faults: [String: [StubResponse]] = [:]
    var afterCalls: [String: [@Sendable () -> StubResponse?]] = [:]
    var calls: [String] = []
    var contentArguments: [String] = []
    var tokens = 0
    var validToken: String?
    var tamperHashes = false
    var counter = 0

    // MARK: Dispatch

    mutating func handle(_ request: URLRequest, body: Data) -> StubResponse {
        let route = request.url?.path() ?? ""
        calls.append(route)
        if var queued = faults[route], !queued.isEmpty {
            let fault = queued.removeFirst()
            faults[route] = queued
            return fault
        }
        if route == "/oauth2/token" {
            return token(String(bytes: body, encoding: .utf8) ?? "")
        }
        guard let validToken, request.value(forHTTPHeaderField: "Authorization") == "Bearer \(validToken)" else {
            return StubResponse(status: 401, body: #"{"error_summary":"expired_access_token/","error":{}}"#)
        }
        let arguments = Self.arguments(request, body: body)
        if let header = request.value(forHTTPHeaderField: "Dropbox-API-Arg") {
            contentArguments.append(header)
        }
        let response = dispatch(route, arguments, request: request, body: body)
        if var queued = afterCalls[route], !queued.isEmpty {
            let change = queued.removeFirst()
            afterCalls[route] = queued
            return change() ?? response
        }
        return response
    }

    private mutating func dispatch(
        _ route: String, _ args: [String: Any], request: URLRequest, body: Data
    ) -> StubResponse {
        let name = String(route.dropFirst(3))
        if let answer = metadataCall(name, args) ?? contentCall(name, args, request: request, body: body) {
            return answer
        }
        return StubResponse(status: 400, body: "Unknown API function: \(route)")
    }

    private mutating func metadataCall(_ name: String, _ args: [String: Any]) -> StubResponse? {
        let path = args["path"] as? String ?? ""
        switch name {
        case "users/get_current_account": return Self.json(["account_id": "dbid:test", "email": "test@example.com"])
        case "files/list_folder": return listFolder(path, limit: args["limit"] as? Int ?? 2000)
        case "files/list_folder/continue": return listContinue(args["cursor"] as? String ?? "")
        case "files/get_metadata": return metadata(path)
        case "files/create_folder_v2": return createFolder(path)
        case "files/delete_v2": return delete(path)
        case "files/move_v2", "files/copy_v2":
            let from = args["from_path"] as? String ?? ""
            return relocate(from, args["to_path"] as? String ?? "", copy: name == "files/copy_v2")
        default: return nil
        }
    }

    private mutating func contentCall(
        _ name: String, _ args: [String: Any], request: URLRequest, body: Data
    ) -> StubResponse? {
        switch name {
        case "files/upload": upload(args, body: body)
        case "files/upload_session/start": startSession(args, body: body)
        case "files/upload_session/append_v2": append(args, body: body)
        case "files/upload_session/finish": finish(args, body: body)
        case "files/download":
            download(args["path"] as? String ?? "", range: request.value(forHTTPHeaderField: "Range"))
        default: nil
        }
    }

    private static func arguments(_ request: URLRequest, body: Data) -> [String: Any] {
        let raw = request.value(forHTTPHeaderField: "Dropbox-API-Arg").map { Data($0.utf8) } ?? body
        return (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
    }

    private mutating func token(_ form: String) -> StubResponse {
        tokens += 1
        let token = "access-\(tokens)"
        validToken = token
        let refresh = form.contains("grant_type=authorization_code") ? #","refresh_token":"refresh-new""# : ""
        return StubResponse(status: 200, body: #"{"access_token":"\#(token)","expires_in":14400\#(refresh)}"#)
    }

    // MARK: Helpers

    static func json(_ object: Any, status: Int = 200) -> StubResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return StubResponse(status: status, data: data)
    }

    static func error(_ summary: String) -> StubResponse {
        json(["error_summary": summary, "error": [:]], status: 409)
    }

    static func parent(_ key: String) -> String {
        guard let slash = key.lastIndex(of: "/") else { return "" }
        return String(key[..<slash])
    }

    func describe(_ entry: Entry) -> [String: Any] {
        let name = entry.display.split(separator: "/").last.map(String.init) ?? ""
        guard !entry.isFolder else {
            return [".tag": "folder", "name": name, "path_display": entry.display, "id": "id:\(name)"]
        }
        var object: [String: Any] = [
            ".tag": "file", "name": name, "path_display": entry.display, "id": "id:\(name)",
            "size": entry.data.count, "rev": entry.rev,
            "content_hash": tamperHashes ? "bad" : DropboxContentHasher.hash(entry.data),
            "server_modified": Date.now.ISO8601Format(),
        ]
        object["client_modified"] = (entry.modified ?? .now).ISO8601Format()
        return object
    }

    /// Creates missing folders above `display`, as Dropbox does.
    mutating func makeParents(_ display: String) {
        var parent = Self.parent(display)
        var missing: [String] = []
        while !parent.isEmpty, entries[parent.lowercased()] == nil {
            missing.append(parent)
            parent = Self.parent(parent)
        }
        for folder in missing.reversed() {
            entries[folder.lowercased()] = Entry(display: folder, isFolder: true)
        }
    }

    mutating func store(_ display: String, data: Data, modified: Date?) {
        counter += 1
        let rev = String(format: "%09x", counter)
        makeParents(display)
        let shown = entries[display.lowercased()]?.display ?? display
        entries[display.lowercased()] = Entry(display: shown, isFolder: false, data: data, rev: rev, modified: modified)
        revisions[rev] = data
    }

    // MARK: Metadata calls

    private func children(of key: String) -> [Entry] {
        entries.filter { Self.parent($0.key) == key }.sorted { $0.key < $1.key }.map(\.value)
    }

    private func listFolder(_ path: String, limit: Int) -> StubResponse {
        let key = path.lowercased()
        if !key.isEmpty {
            guard let entry = entries[key] else { return Self.error("path/not_found/..") }
            guard entry.isFolder else { return Self.error("path/not_folder/..") }
        }
        return page(key, offset: 0, limit: limit)
    }

    private func listContinue(_ cursor: String) -> StubResponse {
        let parts = cursor.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, let offset = Int(parts[1]), let limit = Int(parts[2]) else {
            return Self.error("reset/")
        }
        return page(String(parts[0]), offset: offset, limit: limit)
    }

    private func page(_ key: String, offset: Int, limit: Int) -> StubResponse {
        let all = children(of: key)
        let slice = all.dropFirst(offset).prefix(limit)
        let next = offset + slice.count
        return Self.json([
            "entries": slice.map(describe), "cursor": "\(key)|\(next)|\(limit)", "has_more": next < all.count,
        ])
    }

    private func metadata(_ path: String) -> StubResponse {
        guard !path.isEmpty else { return StubResponse(status: 400, body: "The root folder is unsupported.") }
        guard let entry = entries[path.lowercased()] else { return Self.error("path/not_found/..") }
        return Self.json(describe(entry))
    }

    private mutating func createFolder(_ path: String) -> StubResponse {
        if let existing = entries[path.lowercased()] {
            return Self.error("path/conflict/\(existing.isFolder ? "folder" : "file")/..")
        }
        makeParents(path)
        let entry = Entry(display: path, isFolder: true)
        entries[path.lowercased()] = entry
        return Self.json(["metadata": describe(entry)])
    }

    private mutating func delete(_ path: String) -> StubResponse {
        let key = path.lowercased()
        guard let entry = entries[key] else { return Self.error("path_lookup/not_found/..") }
        entries = entries.filter { $0.key != key && !$0.key.hasPrefix(key + "/") }
        return Self.json(["metadata": describe(entry)])
    }

    private mutating func relocate(_ from: String, _ to: String, copy: Bool) -> StubResponse {
        let source = from.lowercased()
        let target = to.lowercased()
        guard let entry = entries[source] else { return Self.error("from_lookup/not_found/..") }
        if target.hasPrefix(source + "/") {
            return Self.error("duplicated_or_nested_paths/..")
        }
        if target != source, let existing = entries[target] {
            return Self.error("to/conflict/\(existing.isFolder ? "folder" : "file")/..")
        }
        makeParents(to)
        let moved = entries.filter { $0.key == source || $0.key.hasPrefix(source + "/") }
        if !copy {
            for key in moved.keys {
                entries[key] = nil
            }
        }
        for (key, var item) in moved {
            item.display = to + item.display.dropFirst(from.count)
            if copy, !item.isFolder {
                counter += 1
                item.rev = String(format: "%09x", counter)
                revisions[item.rev] = item.data
            }
            entries[target + key.dropFirst(source.count)] = item
        }
        var result = entry
        result.display = to
        return Self.json(["metadata": describe(result)])
    }
}

/// Lets a ``StubResponse`` travel in a `Result`.
struct StubResponseError: Error {
    let response: StubResponse

    init(_ response: StubResponse) {
        self.response = response
    }
}

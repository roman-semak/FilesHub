import ConnectionsTestSupport
import Foundation
import os
@testable import Providers

/// An in-memory Google Drive behind ``StubHTTP``: the API v3 calls the provider uses, with Drive's
/// behaviour where it matters (ids, several parents per id, duplicate names, `q` searches,
/// `name,createdTime` order with page tokens, Workspace files that only export, shortcuts,
/// resumable uploads with `308` answers, trash, `md5Checksum`).
final class FakeGoogleDrive: Sendable {
    let stub: StubHTTP
    private let state: OSAllocatedUnfairLock<FakeDriveState>

    init() {
        let state = OSAllocatedUnfairLock(initialState: FakeDriveState())
        self.state = state
        stub = StubHTTP { request, body in
            state.withLock { $0.handle(request, body: body) }
        }
        let host = stub.host
        state.withLock { $0.host = host }
    }

    var endpoints: GoogleDriveEndpoints {
        GoogleDriveEndpoints(api: stub.url("/drive/v3/"), upload: stub.url("/upload/drive/v3/"))
    }

    /// Answers the next calls of `route` (e.g. `upload.chunk`, `files.list`) with `responses` instead.
    func failNext(_ route: String, _ responses: StubResponse...) {
        state.withLock { $0.faults[route, default: []].append(contentsOf: responses) }
    }

    /// The next call of `route` happens, but its reply is lost (a `500` comes back).
    func loseReplyOfNext(_ route: String) {
        state.withLock { $0.lostReplies.insert(route) }
    }

    /// Makes the current access token invalid, as if it expired early.
    func revokeAccessToken() {
        state.withLock { $0.validToken = nil }
    }

    /// Reports a wrong `md5Checksum` for every file.
    func tamperWithChecksums() {
        state.withLock { $0.tamperChecksums = true }
    }

    /// The next upload chunk is only partly stored: Drive confirms at most `bytes` of it.
    func confirmOnlyPartOfNextChunk(_ bytes: Int) {
        state.withLock { $0.partialChunk = bytes }
    }

    /// Routes called so far (`files.list`, `upload.chunk`, `token`…), faults included.
    var calls: [String] {
        state.withLock { $0.calls }
    }

    /// The `Content-Range` headers of upload chunks, in order.
    var contentRanges: [String] {
        state.withLock { $0.contentRanges }
    }

    /// The query of every `files.list` call.
    var listQueries: [[String: String]] {
        state.withLock { $0.listQueries }
    }

    /// Open upload sessions.
    var openSessions: Int {
        state.withLock { $0.sessions.count }
    }

    // MARK: Seeding

    /// Adds an item under the folder at `folder` (made if missing), even if the name is taken.
    @discardableResult
    func add(
        _ folder: String, _ name: String, data: Data = Data(), mimeType: String = "application/octet-stream",
        shortcutTo target: String? = nil
    ) -> String {
        state.withLock { state in
            let parent = state.folderID(folder)
            return state.insert(name: name, mimeType: mimeType, parent: parent, data: data, target: target)
        }
    }

    /// Adds a file at `path` (folders made as needed). Returns its id.
    @discardableResult
    func put(_ path: String, _ data: Data) -> String {
        let (folder, name) = Self.split(path)
        return add(folder, name, data: data)
    }

    /// Runs `change` right after the next answered call of `route`: something happens in Drive
    /// between two requests of the provider, at a deterministic point.
    func afterNext(_ route: String, _ change: @escaping @Sendable (inout FakeDriveState) -> Void) {
        state.withLock { $0.afterCalls[route, default: []].append(change) }
    }

    /// Saves new content for the item at `path` as a new head revision (another device saved it).
    func replace(_ path: String, _ data: Data) {
        state.withLock { $0.replace(path, data) }
    }

    // MARK: Inspecting

    /// The item at `path`, found by names (the oldest when names repeat), not trashed.
    func item(_ path: String) -> FakeDriveState.Item? {
        state.withLock { state in state.lookup(path).flatMap { state.items[$0] } }
    }

    /// The item with `id`, trashed or not.
    func item(id: String) -> FakeDriveState.Item? {
        state.withLock { $0.items[id] }
    }

    func content(_ path: String) -> Data? {
        item(path)?.data
    }

    func exists(_ path: String) -> Bool {
        item(path) != nil
    }

    /// Names of the items (not trashed) in the folder at `path`, sorted.
    func names(in path: String) -> [String] {
        state.withLock { state in
            guard let id = state.lookup(path) else { return [] }
            return state.children(of: id).map(\.name)
        }
    }

    static func split(_ path: String) -> (folder: String, name: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", path) }
        return (String(path[..<slash]), String(path[path.index(after: slash)...]))
    }
}

/// The fake's items and bookkeeping. The root folder's id is `root`, Drive's alias for it.
struct FakeDriveState {
    struct Item {
        var id: String
        var name: String
        var mimeType: String
        var parents: [String]
        var data = Data()
        var created: Int
        var modified: Date
        var trashed = false
        var target: String?
        /// The head revision of a file with binary content, and the content of every revision kept.
        var revision: String?
        var revisions: [String: Data] = [:]

        var isFolder: Bool {
            mimeType == GoogleDriveAPI.folderType
        }
    }

    struct Session {
        var name: String?
        var parents: [String]?
        var replacing: String?
        var modified: Date?
        var data = Data()
    }

    var host = ""
    var items: [String: Item] = [:]
    var sessions: [String: Session] = [:]
    var faults: [String: [StubResponse]] = [:]
    var lostReplies: Set<String> = []
    var calls: [String] = []
    var contentRanges: [String] = []
    var listQueries: [[String: String]] = []
    var tokens = 0
    var validToken: String?
    var tamperChecksums = false
    var partialChunk: Int?
    var counter = 0
    /// Changes made right after the next answered call of a route (see ``FakeGoogleDrive/afterNext(_:_:)``).
    var afterCalls: [String: [@Sendable (inout FakeDriveState) -> Void]] = [:]

    // MARK: Dispatch

    mutating func handle(_ request: URLRequest, body: Data) -> StubResponse {
        let parts = (request.url?.path() ?? "").split(separator: "/").map(String.init)
        let method = request.httpMethod ?? "GET"
        let query = Self.query(request)
        let route = Self.route(method, parts, query)
        calls.append(route)
        if var queued = faults[route], !queued.isEmpty {
            let fault = queued.removeFirst()
            faults[route] = queued
            return fault
        }
        if route == "token" {
            return token(String(bytes: body, encoding: .utf8) ?? "")
        }
        guard let validToken, request.value(forHTTPHeaderField: "Authorization") == "Bearer \(validToken)" else {
            return Self.error(401, "authError", "Invalid Credentials")
        }
        // `/drive/v3/files/{id}…` and `/upload/drive/v3/files/{id}`.
        let idIndex = parts.first == "upload" ? 4 : 3
        let call = Call(
            route: route, id: parts.count > idIndex ? parts[idIndex] : "", last: parts.last ?? "",
            request: request, query: query, body: body,
            args: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        )
        let response = metadataCall(call) ?? contentCall(call)
            ?? StubResponse(status: 404, body: "Unknown route \(method) \(parts)")
        if var queued = afterCalls[route], !queued.isEmpty {
            let change = queued.removeFirst()
            afterCalls[route] = queued
            change(&self)
        }
        if lostReplies.remove(route) != nil {
            return StubResponse(status: 500)
        }
        return response
    }

    /// One request, taken apart.
    struct Call {
        let route: String
        /// The file id in the path, if any.
        let id: String
        /// The last path component (an upload session's key).
        let last: String
        let request: URLRequest
        let query: [String: String]
        let body: Data
        let args: [String: Any]
    }

    /// A short name for a request: `files.list`, `upload.chunk`…
    static func route(_ method: String, _ parts: [String], _ query: [String: String]) -> String {
        switch (parts.first, parts.count) {
        case ("token", _): "token"
        case ("upload", _): method == "PUT" ? "upload.chunk" : method == "DELETE" ? "upload.cancel" : "upload.start"
        case ("drive", 3): parts[2] == "about" ? "about" : method == "GET" ? "files.list" : "files.create"
        case ("drive", 4): fileRoute(method, query)
        // `files/{id}/copy` and `files/{id}/export`.
        case ("drive", 5): "files.\(parts[4])"
        // `files/{id}/revisions/{revisionId}`.
        case ("drive", 6): query["alt"] == "media" ? "revisions.media" : "revisions.get"
        default: "\(method) \(parts.joined(separator: "/"))"
        }
    }

    private static func fileRoute(_ method: String, _ query: [String: String]) -> String {
        switch method {
        case "PATCH": "files.update"
        case "DELETE": "files.delete"
        default: query["alt"] == "media" ? "files.media" : "files.get"
        }
    }

    private mutating func metadataCall(_ call: Call) -> StubResponse? {
        let id = call.id
        return switch call.route {
        case "about": Self.json(["user": ["displayName": "Test", "emailAddress": "test@example.com"]])
        case "files.list": list(call.query)
        case "files.get": items[id].map { Self.json(describe($0)) } ?? Self.notFound(id)
        case "files.create": create(call.args)
        case "files.update": update(id, call.query, call.args)
        case "files.delete": delete(id)
        case "files.copy": copy(id, call.args)
        default: nil
        }
    }

    private mutating func contentCall(_ call: Call) -> StubResponse? {
        let range = call.request.value(forHTTPHeaderField: "Range")
        let contentRange = call.request.value(forHTTPHeaderField: "Content-Range") ?? ""
        return switch call.route {
        case "files.media": media(call.id, range: range)
        case "revisions.media": revisionMedia(call.id, call.last, range: range)
        case "files.export": export(call.id, as: call.query["mimeType"] ?? "")
        case "upload.start": startUpload(replacing: call.id.isEmpty ? nil : call.id, call.args)
        case "upload.chunk": chunk(call.last, range: contentRange, call.body)
        case "upload.cancel": cancelUpload(call.last)
        default: nil
        }
    }

    private mutating func token(_ form: String) -> StubResponse {
        tokens += 1
        let token = "access-\(tokens)"
        validToken = token
        let refresh = form.contains("grant_type=authorization_code") ? #","refresh_token":"refresh-new""# : ""
        return StubResponse(status: 200, body: #"{"access_token":"\#(token)","expires_in":3599\#(refresh)}"#)
    }

    // MARK: Helpers

    static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    }

    static func json(_ object: Any, status: Int = 200, headers: [String: String] = [:]) -> StubResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return StubResponse(status: status, data: data, headers: headers)
    }

    static func error(_ code: Int, _ reason: String, _ message: String) -> StubResponse {
        json(
            ["error": ["code": code, "message": message, "errors": [["reason": reason, "message": message]]]],
            status: code
        )
    }

    static func notFound(_ id: String) -> StubResponse {
        error(404, "notFound", "File not found: \(id).")
    }
}

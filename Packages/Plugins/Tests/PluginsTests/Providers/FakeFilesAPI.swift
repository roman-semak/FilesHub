import Core
import Foundation
import VFS
import VFSTestSupport
@testable import Plugins

/// The imaginary API of `docs/plugins/example-provider`, served from memory: a fake HTTP layer
/// for provider tests (no real network). Files live in an ``InMemoryProvider``; uploads are staged
/// here and only written on commit, like the real thing should.
actor FakeFilesAPI: PluginHTTPTransport {
    static let host = "files.example.com"
    static let token = "test-token-123"

    let files = InMemoryProvider(batchSize: 50, chunkSize: 4096)
    /// Entries per `list` page, to exercise the cursor.
    var pageSize = 40
    private struct Upload {
        var path: VFSPath
        var overwrite: Bool
        var data = Data()
    }

    private var uploads: [String: Upload] = [:]
    private var nextUpload = 0
    /// Every request, as received (secrets already filled in by the fetcher).
    private(set) var requests: [PluginHTTPRequest] = []
    /// Answers a request instead of the API when it returns non-nil (fault injection).
    private var interceptor: (@Sendable (PluginHTTPRequest) async -> PluginHTTPResponse?)?

    var stagedUploads: Int {
        uploads.count
    }

    func intercept(_ handler: (@Sendable (PluginHTTPRequest) async -> PluginHTTPResponse?)?) {
        interceptor = handler
    }

    func setPageSize(_ size: Int) {
        pageSize = size
    }

    func send(_ request: PluginHTTPRequest, maxResponseBytes _: Int) async throws -> PluginHTTPResponse {
        requests.append(request)
        if let interceptor, let answer = await interceptor(request) {
            return answer
        }
        guard request.url.host() == Self.host else { return Self.error(404, "notFound") }
        guard request.headers["Authorization"] == "Bearer \(Self.token)" else { return Self.error(401, "unauthorized") }
        do {
            return try await route(request)
        } catch let error as VFSError {
            return Self.response(for: error)
        } catch {
            return Self.error(400, "badRequest")
        }
    }

    private func route(_ request: PluginHTTPRequest) async throws -> PluginHTTPResponse {
        let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
        let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
        let route = request.url.path()
        let path = try query["path"].map { try VFSPath($0) } ?? .root
        switch (request.method, route) {
        case ("GET", "/v1/stat"): return try await .json(Self.entry(files.stat(path)))
        case ("GET", "/v1/list"): return try await list(path, cursor: query["cursor"])
        case ("GET", "/v1/content"): return try await content(path, range: request.headers["Range"])
        case ("POST", "/v1/folders"):
            try await files.makeDirectory(VFSPath(Self.body(request)["path"] as? String ?? ""))
            return .json([:])
        case ("POST", "/v1/move"):
            let body = try Self.body(request)
            try await files.move(VFSPath(body["from"] as? String ?? ""), to: VFSPath(body["to"] as? String ?? ""))
            return .json([:])
        case ("POST", "/v1/delete"):
            let body = try Self.body(request)
            try await files.delete(
                VFSPath(body["path"] as? String ?? ""),
                recursive: body["recursive"] as? Bool ?? false
            )
            return .json([:])
        case ("POST", "/v1/uploads"):
            let body = try Self.body(request)
            nextUpload += 1
            let id = "u\(nextUpload)"
            uploads[id] = try Upload(
                path: VFSPath(body["path"] as? String ?? ""),
                overwrite: body["overwrite"] as? Bool ?? false
            )
            return .json(["id": id])
        default:
            return try await uploadStep(request, route: route, query: query)
        }
    }

    private func uploadStep(
        _ request: PluginHTTPRequest, route: String, query: [String: String]
    ) async throws -> PluginHTTPResponse {
        let parts = route.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[1] == "uploads", var upload = uploads[parts[2]] else {
            return Self.error(404, "notFound")
        }
        let id = parts[2]
        switch (request.method, parts.count) {
        case ("PUT", 3):
            guard Int(query["offset"] ?? "") == upload.data.count else { return Self.error(400, "badOffset") }
            upload.data.append(request.body ?? Data())
            uploads[id] = upload
            return .json([:])
        case ("POST", 4) where parts[3] == "commit":
            uploads[id] = nil
            try await files.writeAll(upload.path, data: upload.data, options: .init(overwrite: upload.overwrite))
            return .json([:])
        case ("DELETE", 3):
            uploads[id] = nil
            return .json([:])
        default:
            return Self.error(404, "notFound")
        }
    }

    private func list(_ path: VFSPath, cursor: String?) async throws -> PluginHTTPResponse {
        let all = try await files.listAll(path).sorted { $0.name < $1.name }
        let start = Int(cursor ?? "0") ?? 0
        let end = min(all.count, start + pageSize)
        let page = all[start ..< end].map(Self.entry)
        return .json(["entries": page, "next": end < all.count ? String(end) : NSNull()])
    }

    private func content(_ path: VFSPath, range: String?) async throws -> PluginHTTPResponse {
        let data = try await files.readAll(path)
        guard let range, range.hasPrefix("bytes=") else { return PluginHTTPResponse(status: 200, body: data) }
        let bounds = range.dropFirst(6).split(separator: "-").compactMap { Int($0) }
        guard bounds.count == 2 else { return Self.error(400, "badRange") }
        guard bounds[0] < data.count else { return PluginHTTPResponse(status: 416) }
        return PluginHTTPResponse(status: 206, body: data.subdata(in: bounds[0] ..< min(data.count, bounds[1] + 1)))
    }

    static func entry(_ item: FileItem) -> [String: Any] {
        var entry: [String: Any] = ["name": item.name, "type": item.kind == .directory ? "folder" : "file"]
        entry["size"] = item.size
        entry["modified"] = item.modified.map { $0.formatted(.iso8601) }
        return entry
    }

    private static func body(_ request: PluginHTTPRequest) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any] ?? [:]
    }

    static func error(_ status: Int, _ code: String) -> PluginHTTPResponse {
        .json(["error": code, "message": code], status: status)
    }

    private static func response(for error: VFSError) -> PluginHTTPResponse {
        switch error {
        case .notFound: Self.error(404, "notFound")
        case .alreadyExists: Self.error(409, "alreadyExists")
        case .notADirectory: Self.error(409, "notADirectory")
        case .isADirectory: Self.error(409, "isADirectory")
        case .directoryNotEmpty: Self.error(409, "directoryNotEmpty")
        default: Self.error(400, "failed")
        }
    }
}

extension PluginHTTPResponse {
    static func json(_ object: [String: Any], status: Int = 200) -> PluginHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return PluginHTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data)
    }
}

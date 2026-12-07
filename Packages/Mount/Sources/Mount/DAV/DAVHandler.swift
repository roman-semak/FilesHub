import Core
import Foundation
import os
import VFS

/// A request the handler refuses with a specific status (a WebDAV precondition, not a provider error).
struct DAVRefusal: Error, Sendable {
    let status: HTTPStatus
}

/// Answers WebDAV requests from a ``FileSystemProvider``. It knows nothing about sockets: it gets
/// a parsed request and a body to read, and returns a response, so tests drive it directly.
///
/// A `Sendable` struct whose methods are `nonisolated` async functions: each request runs on the
/// task that serves its connection, and the non-`Sendable` ``RequestBody`` never crosses an actor.
struct DAVHandler: Sendable {
    let provider: any FileSystemProvider
    let paths: DAVPaths
    let overlay = MetadataOverlay()
    let locks = LockTable()

    static let logger = os.Logger(subsystem: "app.dualpane", category: "mount")
    static let allowedMethods = "OPTIONS, PROPFIND, PROPPATCH, GET, HEAD, PUT, DELETE, MKCOL, MOVE, COPY, LOCK, UNLOCK"

    init(provider: any FileSystemProvider, root: VFSPath, volumeName: String) {
        self.provider = provider
        paths = DAVPaths(root: root, volumeName: volumeName)
    }

    /// Serves one request. Errors become status codes; nothing is thrown.
    func handle(_ head: HTTPRequestHead, body: RequestBody) async -> HTTPResponse {
        if head.method == "OPTIONS" {
            return Self.options()
        }
        guard let path = paths.path(for: head.target) else {
            return .error(head.target.hasPrefix("/") ? .notFound : .badRequest)
        }
        do {
            return try await dispatch(head, path: path, body: body)
        } catch {
            let response = Self.response(for: error)
            // Method and status only: paths and names are user data and stay out of the log.
            Self.logger.info("\(head.method, privacy: .public) failed: \(response.status.code, privacy: .public)")
            return response
        }
    }

    private func dispatch(_ head: HTTPRequestHead, path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        switch head.method {
        case "PROPFIND": try await propfind(head, path: path, body: body)
        case "GET": try await get(head, path: path, includeBody: true)
        case "HEAD": try await get(head, path: path, includeBody: false)
        case "PUT": try await put(head, path: path, body: body)
        case "MKCOL": try await makeCollection(path, body: body)
        case "DELETE": try await delete(path)
        default: try await dispatchOther(head, path: path, body: body)
        }
    }

    private func dispatchOther(_ head: HTTPRequestHead, path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        switch head.method {
        case "MOVE": try await transfer(head, from: path, isMove: true)
        case "COPY": try await transfer(head, from: path, isMove: false)
        case "LOCK": try await lock(head, path: path, body: body)
        case "UNLOCK": await unlock(head)
        case "PROPPATCH": try await propPatch(path, body: body)
        default:
            HTTPResponse.error(.methodNotAllowed, headers: HTTPHeaders([("Allow", Self.allowedMethods)]))
        }
    }

    /// `OPTIONS`: class 1 and 2 (locking), which the system client needs to mount read-write.
    static func options() -> HTTPResponse {
        HTTPResponse(.okay, headers: HTTPHeaders([
            ("DAV", "1, 2"), ("Allow", allowedMethods), ("MS-Author-Via", "DAV"),
        ]))
    }

    /// The item at `path`: Finder metadata from the overlay, everything else from the provider.
    /// `nil` when there is none.
    func lookup(_ path: VFSPath) async throws -> FileItem? {
        if path != paths.root, MetadataOverlay.owns(path.name) {
            return await overlay.item(at: path)
        }
        do {
            return try await provider.stat(path)
        } catch VFSError.notFound {
            if path == paths.root {
                return FileItem(path: path, kind: .directory)
            }
            return try await normalizedMatch(path)
        }
    }

    /// macOS may send a name in a different Unicode normalization (NFD vs NFC) than the server
    /// listed it in. When the exact bytes don't exist, the one sibling whose NFC form matches is used.
    private func normalizedMatch(_ path: VFSPath) async throws -> FileItem? {
        guard let parent = path.parent, parent.hasPrefix(paths.root), !path.name.allSatisfy(\.isASCII) else {
            return nil
        }
        let wanted = path.name.precomposedStringWithCanonicalMapping
        guard let siblings = try? await provider.listAll(parent) else { return nil }
        let matches = siblings.filter { $0.name.precomposedStringWithCanonicalMapping == wanted }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The existing folder that will contain `path`, or 409 Conflict (RFC 4918 §9.7.1).
    func requireParentFolder(of path: VFSPath) async throws -> VFSPath {
        guard path != paths.root, let parent = path.parent, parent.hasPrefix(paths.root) else {
            throw DAVRefusal(status: .forbidden)
        }
        guard let folder = try await lookup(parent), folder.kind == .directory else {
            throw DAVRefusal(status: .conflict)
        }
        return try folder.path.appending(path.name)
    }

    /// The response for a failed request.
    static func response(for error: any Error) -> HTTPResponse {
        switch error {
        case let refusal as DAVRefusal: .error(refusal.status)
        case let parse as HTTPParseError: .error(parse.status)
        case let vfs as VFSError: .error(status(for: vfs))
        case is CancellationError: .error(.serviceUnavailable)
        default: .error(.badGateway)
        }
    }

    private static func status(for error: VFSError) -> HTTPStatus {
        switch error {
        case .notFound: .notFound
        case .alreadyExists: .preconditionFailed
        case .notADirectory, .directoryNotEmpty: .conflict
        case .isADirectory: .methodNotAllowed
        case .cannotMoveIntoItself, .permissionDenied, .unsupported: .forbidden
        case .writerClosed: .internalError
        case .cancelled: .serviceUnavailable
        // The provider failed (a lost connection, a server error): the gateway's upstream failed.
        case .crossDevice, .underlying: .badGateway
        }
    }
}

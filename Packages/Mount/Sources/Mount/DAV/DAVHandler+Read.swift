import Core
import Foundation
import VFS

extension DAVHandler {
    /// `PROPFIND` with `Depth: 0` or `1`. The request body is read and ignored: every response
    /// carries the same live properties, which clients accept for `allprop` and named `prop`
    /// requests alike. `Depth: infinity` (also the default) is refused, as RFC 4918 §9.1 allows.
    func propfind(_ head: HTTPRequestHead, path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        _ = try await body.collect(limit: HTTPLimits.maxXMLBody)
        let depth = head.headers["Depth"]?.lowercased()
        guard depth == "0" || depth == "1" else { return .xml(.forbidden, DAVXML.finiteDepthError) }
        guard let item = try await lookup(path) else { return .error(.notFound) }
        let first = DAVXML.response(
            for: item, href: paths.href(for: item.path, isCollection: item.kind == .directory),
            isRoot: item.path == paths.root
        )
        guard depth == "1", item.kind == .directory else {
            return .xml(.multiStatus, DAVXML.multistatusOpen + first + DAVXML.multistatusClose)
        }
        var headers = HTTPHeaders()
        headers.set("Content-Type", "application/xml; charset=\"utf-8\"")
        return HTTPResponse(
            .multiStatus,
            headers: headers,
            body: .stream(listing(item.path, first: first), length: nil)
        )
    }

    /// The multistatus body of a folder, produced batch by batch while the provider lists it, so a
    /// folder with 100k entries is never one big string in memory.
    private func listing(_ folder: VFSPath, first: String) -> AsyncThrowingStream<Data, Error> {
        let provider = provider
        let paths = paths
        let overlay = overlay
        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(Data((DAVXML.multistatusOpen + first).utf8))
                do {
                    for try await batch in provider.list(folder) {
                        let xml = batch.filter(Self.isServed).map { child in
                            DAVXML.response(
                                for: child, href: paths.href(for: child.path, isCollection: child.kind == .directory)
                            )
                        }.joined()
                        if !xml.isEmpty {
                            continuation.yield(Data(xml.utf8))
                        }
                    }
                    let metadata = await overlay.items(in: folder).map {
                        DAVXML.response(for: $0, href: paths.href(for: $0.path, isCollection: false))
                    }
                    continuation.yield(Data((metadata.joined() + DAVXML.multistatusClose).utf8))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // The client went away: stop listing.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Provider entries the mount shows: not sockets/devices, and not names the overlay owns.
    static func isServed(_ item: FileItem) -> Bool {
        item.kind != .other && !MetadataOverlay.owns(item.name)
    }

    /// `GET` and `HEAD`, with a single `Range` when the provider can read ranges.
    func get(_ head: HTTPRequestHead, path: VFSPath, includeBody: Bool) async throws -> HTTPResponse {
        guard let item = try await lookup(path) else { return .error(.notFound) }
        guard item.kind != .directory else {
            return .error(.methodNotAllowed, headers: HTTPHeaders([("Allow", "OPTIONS, PROPFIND")]))
        }
        var headers = HTTPHeaders([("Content-Type", "application/octet-stream")])
        if let modified = item.modified {
            headers.add("Last-Modified", HTTPDate.string(from: modified))
        }
        if let tag = DAVXML.etag(for: item) {
            headers.add("ETag", tag)
        }
        if let data = await overlay.data(at: item.path), MetadataOverlay.owns(item.name) {
            return HTTPResponse(.okay, headers: headers, body: includeBody ? .data(data) : .none)
                .withLength(Int64(data.count), includeBody: includeBody)
        }
        guard let size = item.size else {
            // Size unknown: send it chunked and without ranges.
            return HTTPResponse(
                .okay,
                headers: headers,
                body: includeBody ? .stream(provider.read(item.path, range: nil), length: nil) : .none
            )
        }
        let canRange = provider.capabilities.contains(.randomAccess)
        if canRange {
            headers.add("Accept-Ranges", "bytes")
        }
        if canRange, let value = head.headers["Range"], let requested = ByteRangeHeader(value) {
            guard let range = requested.resolve(size: size) else {
                headers.add("Content-Range", "bytes */\(size)")
                return .error(.rangeNotSatisfiable, headers: headers)
            }
            headers.add("Content-Range", "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)")
            let length = range.upperBound - range.lowerBound
            let body: HTTPResponse
                .Body = includeBody ? .stream(provider.read(item.path, range: range), length: length) : .none
            return HTTPResponse(.partialContent, headers: headers, body: body).withLength(
                length,
                includeBody: includeBody
            )
        }
        let stream = provider.read(item.path, range: nil)
        return HTTPResponse(.okay, headers: headers, body: includeBody ? .stream(stream, length: size) : .none)
            .withLength(size, includeBody: includeBody)
    }
}

private extension HTTPResponse {
    /// `HEAD` answers carry the length of the body they leave out.
    func withLength(_ length: Int64, includeBody: Bool) -> HTTPResponse {
        guard !includeBody else { return self }
        var copy = self
        copy.headers.set("Content-Length", String(length))
        return copy
    }
}

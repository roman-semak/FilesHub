import Core
import Foundation
import VFS

extension DAVHandler {
    /// `PUT`: streams the body into the provider's writer and commits only after the last byte.
    ///
    /// WebDAV `PUT` replaces an existing file; the system client relies on it (it creates a file
    /// with an empty `PUT`, then uploads the content on close). Replacing goes through the
    /// provider's atomic commit (`.dpart` + rename, or multipart completion), so the old content
    /// stays intact until the new body has fully arrived. A body that is cut off, malformed or
    /// cancelled aborts the writer: no partial file appears (ADR 0003, ADR 0017).
    func put(_ head: HTTPRequestHead, path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        // A partial PUT would be mistaken for the whole file (RFC 9110 §14.4).
        guard head.headers["Content-Range"] == nil else { return .error(.badRequest) }
        let target = try await requireParentFolder(of: path)
        if MetadataOverlay.owns(target.name) {
            return try await putMetadata(target, body: body)
        }
        guard provider.capabilities.contains(.write) else { return .error(.forbidden) }
        let existing = try await lookup(target)
        if existing?.kind == .directory {
            return .error(.methodNotAllowed)
        }
        let mustBeNew = head.headers["If-None-Match"]?.trimmingCharacters(in: .whitespaces) == "*"
        if existing != nil, mustBeNew {
            return .error(.preconditionFailed)
        }
        var expectedSize: Int64?
        if case let .length(length) = head.framing {
            expectedSize = length
        }
        let destination = existing?.path ?? target
        let writer = try await provider.write(
            destination, options: WriteOptions(overwrite: !mustBeNew, expectedSize: expectedSize)
        )
        do {
            while let piece = try await body.next() {
                try await writer.write(piece)
            }
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
        return .empty(existing == nil ? .created : .noContent)
    }

    private func putMetadata(_ path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        let data: Data
        do {
            data = try await body.collect(limit: MetadataOverlay.maxFileSize)
        } catch HTTPParseError.bodyTooLarge {
            return .error(.insufficientStorage)
        }
        let existed = await overlay.item(at: path) != nil
        guard await overlay.store(data, at: path) else { return .error(.insufficientStorage) }
        return .empty(existed ? .noContent : .created)
    }

    /// `MKCOL`: one new folder. A body (extended MKCOL) is not supported (415).
    func makeCollection(_ path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        guard try await body.collect(limit: HTTPLimits.maxXMLBody).isEmpty else {
            return .error(.unsupportedMediaType)
        }
        guard !MetadataOverlay.owns(path.name), !MetadataOverlay.isRefusedFolder(path.name),
              provider.capabilities.contains(.makeDirectory)
        else { return .error(.forbidden) }
        if try await lookup(path) != nil {
            return .error(.methodNotAllowed)
        }
        let target = try await requireParentFolder(of: path)
        try await provider.makeDirectory(target)
        return .empty(.created)
    }

    /// `DELETE`: removes a file, or a folder with everything in it (WebDAV has no non-recursive
    /// delete). Finder asks "delete immediately?" before it sends this; there is no Trash on a
    /// network volume (ADR 0017).
    func delete(_ path: VFSPath) async throws -> HTTPResponse {
        guard path != paths.root else { return .error(.forbidden) }
        if MetadataOverlay.owns(path.name) {
            return await overlay.remove(path) ? .empty(.noContent) : .error(.notFound)
        }
        guard provider.capabilities.contains(.delete) else { return .error(.forbidden) }
        guard let item = try await lookup(path) else { return .error(.notFound) }
        try await provider.delete(item.path, recursive: item.kind == .directory)
        await overlay.remove(item.path)
        await locks.forget(item.path)
        return .empty(.noContent)
    }
}

import Foundation

/// The Drive calls the provider makes, one method each.
extension GoogleDriveClient {
    /// `files.get` (metadata only), with `fields` (the usual ones by default).
    func file(_ id: String, fields: String = GoogleDriveAPI.fileFields) async throws -> DriveFile {
        try await call("GET", api("files/\(id)", ["fields": fields]), as: DriveFile.self)
    }

    /// One page of a folder's children (not trashed), in `name,createdTime` order.
    func children(
        of folderID: String, named name: String? = nil, pageSize: Int, pageToken: String?
    ) async throws -> DriveFileList {
        var query = [
            "q": GoogleDriveAPI.childrenQuery(folderID, named: name),
            "fields": GoogleDriveAPI.listFields,
            "pageSize": String(pageSize),
            // The order duplicate names are numbered in: the oldest item keeps the plain name.
            "orderBy": "name,createdTime",
            "includeItemsFromAllDrives": "true",
        ]
        query["pageToken"] = pageToken
        return try await call("GET", api("files", query), as: DriveFileList.self)
    }

    /// `range` of a file's content (`alt=media`); of `revision` (`revisions.get`) if given, so all
    /// chunks of one read come from the same content even if the file is replaced meanwhile.
    func download(_ id: String, revision: String? = nil, range: Range<Int64>) async throws -> Data {
        let path = revision.map { "files/\(id)/revisions/\($0)" } ?? "files/\(id)"
        var request = URLRequest(url: api(path, ["alt": "media"]))
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await perform(request)
        // A server that ignores Range sends the whole file with 200: keep only the part asked for.
        if response.statusCode == 200, data.count > range.count {
            let start = Int(min(range.lowerBound, Int64(data.count)))
            return data.subdata(in: start ..< min(start + range.count, data.count))
        }
        return data
    }

    /// A Workspace file converted to `export`'s format. Drive has no ranges here (and a 10 MB cap).
    func export(_ id: String, as export: GoogleDriveExport) async throws -> Data {
        try await call("GET", api("files/\(id)/export", ["mimeType": export.exportMimeType]))
    }

    /// `files.create` without content (folders).
    func create(_ metadata: DriveMetadata) async throws -> DriveFile {
        try await call("POST", api("files", ["fields": GoogleDriveAPI.fileFields]), json: metadata, as: DriveFile.self)
    }

    /// `files.update`: rename, move between folders (atomic), trash.
    func update(
        _ id: String, _ metadata: DriveMetadata, addParent: String? = nil, removeParent: String? = nil
    ) async throws -> DriveFile {
        var query = ["fields": GoogleDriveAPI.fileFields]
        query["addParents"] = addParent
        query["removeParents"] = removeParent
        return try await call("PATCH", api("files/\(id)", query), json: metadata, as: DriveFile.self)
    }

    /// `files.delete`: permanent, folders with everything in them.
    func delete(_ id: String) async throws {
        try await call("DELETE", api("files/\(id)"))
    }

    /// `files.copy`: a server-side copy of a file.
    func copy(_ id: String, _ metadata: DriveMetadata) async throws -> DriveFile {
        try await call(
            "POST", api("files/\(id)/copy", ["fields": GoogleDriveAPI.fileFields]), json: metadata, as: DriveFile.self
        )
    }

    // MARK: Resumable uploads

    /// Opens a resumable upload session: for a new file, or for new content of `fileID`.
    /// Nothing changes in Drive until the last chunk arrives. Returns the session URL.
    func startUpload(replacing fileID: String?, _ metadata: DriveMetadata) async throws -> URL {
        let query = ["uploadType": "resumable", "fields": GoogleDriveAPI.fileFields]
        var request = URLRequest(url: fileID.map { upload("files/\($0)", query) } ?? upload("files", query))
        request.httpMethod = fileID == nil ? "POST" : "PATCH"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/octet-stream", forHTTPHeaderField: "X-Upload-Content-Type")
        request.httpBody = try GoogleDriveAPI.encoder.encode(metadata)
        let (_, response) = try await perform(request)
        guard let location = response.value(forHTTPHeaderField: "Location"), let session = URL(string: location) else {
            throw GoogleDriveFailure.malformed("upload session without Location")
        }
        return session
    }

    /// The answer to one chunk: how many bytes Drive holds so far, or the finished file.
    enum ChunkResult {
        case incomplete(received: Int64)
        case finished(DriveFile)
    }

    /// Sends `chunk` at `offset`; `total` only with the last chunk.
    func sendChunk(_ session: URL, _ chunk: Data, at offset: Int64, total: Int64?) async throws -> ChunkResult {
        var request = URLRequest(url: session)
        request.httpMethod = "PUT"
        let size = total.map(String.init) ?? "*"
        let span = chunk.isEmpty ? "*" : "\(offset)-\(offset + Int64(chunk.count) - 1)"
        request.setValue("bytes \(span)/\(size)", forHTTPHeaderField: "Content-Range")
        request.httpBody = chunk
        // 308 "Resume Incomplete" is how Drive acknowledges every chunk but the last.
        let (data, response) = try await perform(request) { (200 ..< 300).contains($0) || $0 == 308 }
        guard response.statusCode == 308 else {
            return try .finished(decode(data, as: DriveFile.self))
        }
        // `Range: bytes=0-N` means N + 1 bytes are stored; no header means none.
        let received = response.value(forHTTPHeaderField: "Range")
            .flatMap { $0.split(separator: "-").last.flatMap { Int64($0) } }
            .map { $0 + 1 } ?? 0
        return .incomplete(received: received)
    }

    /// Discards an unfinished upload session (Drive answers `499`). Errors are ignored: an
    /// abandoned session is invisible and expires after a week anyway.
    func cancelUpload(_ session: URL) async {
        var request = URLRequest(url: session)
        request.httpMethod = "DELETE"
        _ = try? await perform(request) { _ in true }
    }
}

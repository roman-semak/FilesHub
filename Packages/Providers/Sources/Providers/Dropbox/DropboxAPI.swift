import Core
import Foundation

/// The parts of the Dropbox API v2 the provider uses: arguments and results as Codable types.
/// Field names are Dropbox's (snake case); unions are `{".tag": …}` objects.
enum DropboxAPI {
    /// A Dropbox path for a ``VFSPath``. The root is the empty string, not `/`.
    static func path(_ path: VFSPath) -> String {
        path.isRoot ? "" : path.string
    }

    /// Arguments of content calls travel in the `Dropbox-API-Arg` header, which must be ASCII:
    /// every other character is written as a JSON `\uXXXX` escape (UTF-16, so emoji become pairs).
    static func headerJSON(_ argument: some Encodable) throws -> String {
        let json = try String(bytes: encoder.encode(argument), encoding: .utf8) ?? "{}"
        var ascii = ""
        ascii.reserveCapacity(json.utf16.count)
        for unit in json.utf16 {
            if unit < 0x7F {
                ascii.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
            } else {
                ascii += String(format: "\\u%04x", unit)
            }
        }
        return ascii
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// `2015-05-12T15:50:38Z`: Dropbox takes whole seconds only.
    static func timestamp(_ date: Date) -> String {
        date.ISO8601Format()
    }
}

// MARK: - Arguments

struct DropboxPathArg: Encodable {
    let path: String
}

struct DropboxListFolderArg: Encodable {
    let path: String
    let limit: Int
    let includeNonDownloadableFiles = true

    enum CodingKeys: String, CodingKey {
        case path, limit
        case includeNonDownloadableFiles = "include_non_downloadable_files"
    }
}

struct DropboxCursorArg: Encodable {
    let cursor: String
}

struct DropboxCreateFolderArg: Encodable {
    let path: String
    let autorename = false
}

struct DropboxRelocationArg: Encodable {
    let fromPath: String
    let toPath: String
    let autorename = false

    enum CodingKeys: String, CodingKey {
        case fromPath = "from_path"
        case toPath = "to_path"
        case autorename
    }
}

/// `{".tag": "add"}` or `{".tag": "overwrite"}`.
struct DropboxWriteMode: Encodable {
    let tag: String

    enum CodingKeys: String, CodingKey {
        case tag = ".tag"
    }
}

/// Where and how an upload is committed. `strict_conflict` makes "add" fail even when the
/// existing file has the same content (otherwise Dropbox calls that a success).
struct DropboxCommitInfo: Encodable {
    let path: String
    let mode: DropboxWriteMode
    let autorename = false
    let clientModified: String?
    let strictConflict = true

    init(path: String, overwrite: Bool, modified: Date?) {
        self.path = path
        mode = DropboxWriteMode(tag: overwrite ? "overwrite" : "add")
        clientModified = modified.map(DropboxAPI.timestamp)
    }

    enum CodingKeys: String, CodingKey {
        case path, mode, autorename
        case clientModified = "client_modified"
        case strictConflict = "strict_conflict"
    }
}

/// `files/upload`: the commit info plus the hash of the body.
struct DropboxUploadArg: Encodable {
    let commit: DropboxCommitInfo
    let contentHash: String

    func encode(to encoder: any Encoder) throws {
        try commit.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(contentHash, forKey: .contentHash)
    }

    enum CodingKeys: String, CodingKey {
        case contentHash = "content_hash"
    }
}

struct DropboxSessionCursor: Encodable {
    let sessionID: String
    let offset: Int64

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case offset
    }
}

struct DropboxSessionStartArg: Encodable {
    let close = false
    let contentHash: String

    enum CodingKeys: String, CodingKey {
        case close
        case contentHash = "content_hash"
    }
}

struct DropboxSessionAppendArg: Encodable {
    let cursor: DropboxSessionCursor
    let close = false
    let contentHash: String

    enum CodingKeys: String, CodingKey {
        case cursor, close
        case contentHash = "content_hash"
    }
}

struct DropboxSessionFinishArg: Encodable {
    let cursor: DropboxSessionCursor
    let commit: DropboxCommitInfo
    let contentHash: String

    enum CodingKeys: String, CodingKey {
        case cursor, commit
        case contentHash = "content_hash"
    }
}

// MARK: - Results

/// A file or folder. Dropbox paths are case-insensitive but keep the case they were made with.
struct DropboxMetadata: Decodable {
    enum Tag: String, Decodable {
        case file, folder, deleted
    }

    let tag: Tag
    let name: String
    let size: Int64?
    let clientModified: Date?
    let serverModified: Date?
    let rev: String?
    let contentHash: String?

    enum CodingKeys: String, CodingKey {
        case tag = ".tag"
        case name, size, rev
        case clientModified = "client_modified"
        case serverModified = "server_modified"
        case contentHash = "content_hash"
    }

    /// The item at `path`; `client_modified` is the time the file had on the uploading computer.
    func item(at path: VFSPath) -> FileItem {
        FileItem(
            path: path,
            kind: tag == .folder ? .directory : .file,
            size: tag == .folder ? nil : size,
            modified: tag == .folder ? nil : clientModified ?? serverModified
        )
    }
}

/// The answer of `*_v2` calls that change one item.
struct DropboxMetadataResult: Decodable {
    let metadata: DropboxMetadata
}

struct DropboxListFolderResult: Decodable {
    let entries: [DropboxMetadata]
    let cursor: String
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case entries, cursor
        case hasMore = "has_more"
    }
}

struct DropboxSessionStartResult: Decodable {
    let sessionID: String

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}

/// The body of a `409` answer: `error_summary` is a `/`-separated path of union tags,
/// e.g. `path/not_found/..`.
struct DropboxErrorBody: Decodable {
    let errorSummary: String

    enum CodingKeys: String, CodingKey {
        case errorSummary = "error_summary"
    }
}

/// No arguments or no result worth decoding.
struct DropboxEmpty: Codable {}

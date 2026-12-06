import Foundation

/// The parts of the Drive API v3 the provider uses: constants, query helpers and Codable types.
enum GoogleDriveAPI {
    static let folderType = "application/vnd.google-apps.folder"
    static let shortcutType = "application/vnd.google-apps.shortcut"
    /// Every Google Workspace type (Docs, Sheets, Forms…) starts with this.
    static let workspacePrefix = "application/vnd.google-apps."

    /// The fields the provider reads of a file. Asking only for these keeps answers small.
    static let fileFields =
        "id,name,mimeType,size,modifiedTime,createdTime,md5Checksum,shortcutDetails(targetId,targetMimeType)"
    /// What a read asks for: also the head revision, which the read's chunks are then pinned to.
    static let readFields = "\(fileFields),headRevisionId"
    static let listFields = "nextPageToken,files(\(fileFields))"

    /// A string literal for a `q` search: `'…'` with `'` and `\` escaped.
    static func literal(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        return "'\(escaped)'"
    }

    /// The children of a folder that aren't in the trash, optionally only those named `name`.
    static func childrenQuery(_ folderID: String, named name: String? = nil) -> String {
        var query = "\(literal(folderID)) in parents and trashed = false"
        if let name {
            query += " and name = \(literal(name))"
        }
        return query
    }

    /// `base` + `path` + a query where everything but unreserved characters is percent-encoded
    /// (Foundation would leave `+` alone, which Google reads as a space). Keys are sorted.
    static func url(_ base: URL, _ path: String, _ query: [String: String] = [:]) -> URL {
        let unreserved =
            CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = query.sorted { $0.key < $1.key }.map { key, value in
            let value = value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
            return "\(key)=\(value)"
        }
        let url = path.isEmpty ? base : base.appending(path: path)
        guard !encoded.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.percentEncodedQuery = encoded.joined(separator: "&")
        return components.url ?? url
    }

    /// RFC 3339 with milliseconds, as Drive writes it.
    static func timestamp(_ date: Date) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return encoder
    }()

    /// Drive's times have milliseconds (`2024-01-02T03:04:05.678Z`), which `.iso8601` rejects.
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            if let date = (try? precise.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
        }
        return decoder
    }()
}

// MARK: - Results

/// A file, folder or shortcut as Drive describes it.
struct DriveFile: Decodable, Sendable {
    struct Shortcut: Decodable, Sendable {
        let targetId: String
        let targetMimeType: String?
    }

    let id: String
    let name: String
    let mimeType: String
    let size: Int64?
    let modifiedTime: Date?
    let createdTime: Date?
    let md5Checksum: String?
    let shortcutDetails: Shortcut?
    /// The current revision of a file with binary content (only when asked for, see
    /// ``GoogleDriveAPI/readFields``); Workspace files and folders have none.
    let headRevisionId: String?

    enum CodingKeys: String, CodingKey {
        case id, name, mimeType, size, modifiedTime, createdTime, md5Checksum, shortcutDetails, headRevisionId
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        mimeType = try container.decodeIfPresent(String.self, forKey: .mimeType) ?? ""
        // `int64` values come as JSON strings in Drive's answers.
        if let text = try? container.decodeIfPresent(String.self, forKey: .size) {
            size = Int64(text)
        } else {
            size = try container.decodeIfPresent(Int64.self, forKey: .size)
        }
        modifiedTime = try container.decodeIfPresent(Date.self, forKey: .modifiedTime)
        createdTime = try container.decodeIfPresent(Date.self, forKey: .createdTime)
        md5Checksum = try container.decodeIfPresent(String.self, forKey: .md5Checksum)
        shortcutDetails = try container.decodeIfPresent(Shortcut.self, forKey: .shortcutDetails)
        headRevisionId = try container.decodeIfPresent(String.self, forKey: .headRevisionId)
    }
}

/// One page of `files.list`.
struct DriveFileList: Decodable {
    let files: [DriveFile]
    let nextPageToken: String?
}

/// Drive's error answer: `{"error": {"code": 403, "message": "…", "errors": [{"reason": "…"}]}}`.
struct DriveErrorBody: Decodable {
    struct Detail: Decodable {
        let code: Int?
        let message: String?
        let errors: [Reason]?
    }

    struct Reason: Decodable {
        let reason: String?
    }

    let error: Detail

    /// The first `reason`, e.g. `userRateLimitExceeded`.
    var reason: String? {
        error.errors?.compactMap(\.reason).first
    }
}

// MARK: - Arguments

/// Metadata sent with `files.create`, `files.update`, `files.copy` and resumable uploads.
/// `nil` fields are left out.
struct DriveMetadata: Encodable {
    var name: String?
    var mimeType: String?
    var parents: [String]?
    var modifiedTime: String?
    var trashed: Bool?
}

import Core
import Foundation

/// Checks what a provider script returned and turns it into ``FileItem``s. Nothing a script returns
/// is trusted: names that are empty, `.`, `..`, contain `/` or control characters, wrong types,
/// negative or fractional sizes and bad dates are all refused with
/// ``JSProviderError/invalidResponse(_:)``.
enum JSProviderDecoding {
    /// Longest name accepted, in UTF-8 bytes.
    static let maxNameBytes = 1024
    /// Longest symlink target accepted, in UTF-8 bytes.
    static let maxLinkBytes = 4096
    /// Largest size accepted (the largest integer a JavaScript number holds exactly).
    static let maxSize = Double(1 << 53)

    /// One listing page: `[entries]` or `{ items: [entries], cursor: "next" | null }`.
    static func page(
        _ value: PluginValue,
        limit: Int
    ) throws(JSProviderError) -> (entries: [PluginValue], cursor: String?) {
        let entries: [PluginValue]
        var cursor: String?
        if let array = value.array {
            entries = array
        } else if let items = value["items"]?.array {
            entries = items
            switch value["cursor"] {
            case nil, .null?: cursor = nil
            case let .string(next)? where !next.isEmpty && next.utf8.count <= 4096: cursor = next
            default: throw .invalidResponse("cursor must be a string or null")
            }
        } else {
            throw .invalidResponse("list must return an array or { items, cursor }")
        }
        guard entries.count <= limit else { throw .invalidResponse("too many entries in one page") }
        return (entries, cursor)
    }

    /// A listed entry: it must have a valid `name`; its path is `parent/name`.
    static func child(_ value: PluginValue, in parent: VFSPath) throws(JSProviderError) -> FileItem {
        guard let name = value["name"]?.string else { throw .invalidResponse("an entry has no name") }
        guard name.utf8.count <= maxNameBytes, !name.unicodeScalars.contains(where: isControl) else {
            throw .invalidResponse("an entry’s name is too long or has control characters")
        }
        let path: VFSPath
        do {
            path = try parent.appending(name)
        } catch {
            throw .invalidResponse("“\(name.prefix(64))” isn’t a valid name")
        }
        return try item(value, at: path)
    }

    /// An entry's metadata at a known `path` (`stat` results; `name` is ignored).
    static func item(_ value: PluginValue, at path: VFSPath) throws(JSProviderError) -> FileItem {
        guard case .object = value else { throw .invalidResponse("an entry must be an object") }
        let kind = try kind(value["kind"])
        let target = try symlinkTarget(value["symlinkTarget"], kind: kind)
        let hidden: Bool?
        switch value["hidden"] {
        case nil, .null?: hidden = nil
        case let .bool(flag)?: hidden = flag
        default: throw .invalidResponse("hidden must be a boolean")
        }
        return try FileItem(
            path: path, kind: kind,
            size: kind == .directory ? nil : size(value["size"]),
            modified: date(value["modified"], key: "modified"),
            created: date(value["created"], key: "created"),
            permissions: permissions(value["permissions"]),
            isHidden: hidden, symlinkTarget: target
        )
    }

    private static func kind(_ value: PluginValue?) throws(JSProviderError) -> FileKind {
        switch value?.string {
        case "file": .file
        case "directory": .directory
        case "symlink": .symlink
        case "other": .other
        default: throw .invalidResponse("kind must be file, directory, symlink or other")
        }
    }

    private static func size(_ value: PluginValue?) throws(JSProviderError) -> Int64? {
        switch value {
        case nil, .null?: nil
        case let .number(number)? where number >= 0 && number <= maxSize && number.rounded() == number:
            Int64(number)
        default: throw .invalidResponse("size must be a whole number of bytes")
        }
    }

    private static func date(_ value: PluginValue?, key: String) throws(JSProviderError) -> Date? {
        switch value {
        case nil, .null?:
            return nil
        case let .number(milliseconds)? where milliseconds.isFinite && abs(milliseconds) < 1e15:
            return Date(timeIntervalSince1970: milliseconds / 1000)
        case let .string(text)?:
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            if let date = (try? Date(text, strategy: fractional)) ?? (try? Date(text, strategy: .iso8601)) {
                return date
            }
            throw .invalidResponse("\(key) must be milliseconds or an ISO 8601 date")
        default:
            throw .invalidResponse("\(key) must be milliseconds or an ISO 8601 date")
        }
    }

    private static func permissions(_ value: PluginValue?) throws(JSProviderError) -> UInt16? {
        switch value {
        case nil, .null?: nil
        case let .number(bits)? where bits >= 0 && bits <= 0o7777 && bits.rounded() == bits: UInt16(bits)
        default: throw .invalidResponse("permissions must be POSIX mode bits")
        }
    }

    private static func symlinkTarget(_ value: PluginValue?, kind: FileKind) throws(JSProviderError) -> String? {
        switch value {
        case nil, .null?: nil
        case let .string(target)? where kind == .symlink && target.utf8.count <= maxLinkBytes: target
        default: throw .invalidResponse("symlinkTarget must be a string on a symlink")
        }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || scalar.value == 0x7F
    }
}

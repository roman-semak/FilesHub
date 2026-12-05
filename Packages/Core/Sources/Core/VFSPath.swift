/// An absolute, provider-agnostic path inside a single file system provider.
///
/// `VFSPath` is just a list of components, so it never carries a scheme, host or credentials.
/// The provider it belongs to is tracked separately (see ``ProviderID``). Names are stored
/// exactly as the provider reports them. Unicode is not normalized, because some providers
/// (SFTP, S3) treat NFC and NFD names as different files.
public struct VFSPath: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Path components from the root, e.g. `["Users", "roman"]` for `/Users/roman`.
    public let components: [String]

    /// The root path `/`.
    public static let root = VFSPath(validatedComponents: [])

    /// Parses an absolute path string. Repeated slashes and `.` are removed, and `..` is resolved.
    /// - Throws: ``CoreError/notAbsolute(_:)`` if `string` does not start with `/`.
    public init(_ string: String) throws(CoreError) {
        guard string.hasPrefix("/") else { throw .notAbsolute(string) }
        var result: [String] = []
        for part in string.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": _ = result.popLast() // `..` above root stays at root, like POSIX.
            default: result.append(String(part))
            }
        }
        self.init(validatedComponents: result)
    }

    private init(validatedComponents: [String]) {
        components = validatedComponents
    }

    /// `true` for `/`.
    public var isRoot: Bool {
        components.isEmpty
    }

    /// The last component, or `/` for the root.
    public var name: String {
        components.last ?? "/"
    }

    /// The parent directory, or `nil` for the root.
    public var parent: VFSPath? {
        isRoot ? nil : VFSPath(validatedComponents: Array(components.dropLast()))
    }

    /// Returns this path with one more component appended.
    /// - Throws: ``CoreError/invalidName(_:)`` if `name` is empty, `.`, `..` or contains `/`.
    ///   Remote servers can return such names, and accepting them silently could make an
    ///   operation touch a different file.
    public func appending(_ name: String) throws(CoreError) -> VFSPath {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw .invalidName(name)
        }
        return VFSPath(validatedComponents: components + [name])
    }

    /// Every path from the root down to and including this one, e.g. `/`, `/Users`, `/Users/roman`.
    public var lineage: [VFSPath] {
        (0 ... components.count).map { VFSPath(validatedComponents: Array(components.prefix($0))) }
    }

    /// `true` if `self` equals `other` or is inside it.
    public func hasPrefix(_ other: VFSPath) -> Bool {
        components.starts(with: other.components)
    }

    /// The path as a POSIX-style string, e.g. `/Users/roman`.
    public var string: String {
        "/" + components.joined(separator: "/")
    }

    public var description: String {
        string
    }

    /// Swift's `String ==` uses Unicode canonical equivalence, so "é" (NFC) == "e\u{301}" (NFD).
    /// Remote file systems treat them as two different files, so paths compare by raw UTF-8 bytes.
    public static func == (lhs: VFSPath, rhs: VFSPath) -> Bool {
        lhs.components.count == rhs.components.count
            && zip(lhs.components, rhs.components).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(components.count)
        for component in components {
            hasher.combine(component.utf8.count)
            for byte in component.utf8 {
                hasher.combine(byte)
            }
        }
    }
}

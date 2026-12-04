/// Stable identifier of a file system provider instance, e.g. `local` or the id of a saved SFTP connection.
public struct ProviderID: Hashable, Sendable, Codable, CustomStringConvertible {
    /// The raw identifier. It must not contain credentials or full URLs, because it may be logged.
    public let rawValue: String

    /// Creates an identifier from a raw string.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }
}

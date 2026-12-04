import Foundation

/// Options for ``FileSystemProvider/write(_:options:)``.
public struct WriteOptions: Hashable, Sendable {
    /// Replace an existing file on commit. Callers must get this from a conflict policy, never default to it.
    public var overwrite: Bool
    /// Expected total size, if known (lets providers preallocate or choose multipart upload).
    public var expectedSize: Int64?
    /// Modification date to set on the committed file, if the provider supports it.
    public var modified: Date?

    /// Creates options. By default an existing file is never overwritten.
    public init(overwrite: Bool = false, expectedSize: Int64? = nil, modified: Date? = nil) {
        self.overwrite = overwrite
        self.expectedSize = expectedSize
        self.modified = modified
    }
}

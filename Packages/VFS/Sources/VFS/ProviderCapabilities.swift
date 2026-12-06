import Core

/// Feature flags of a ``FileSystemProvider``.
public struct ProviderCapabilities: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// `write` is supported.
    public static let write = ProviderCapabilities(rawValue: 1 << 0)
    /// `move` (rename) is supported. S3, for example, has no rename.
    public static let move = ProviderCapabilities(rawValue: 1 << 1)
    /// `delete` is supported.
    public static let delete = ProviderCapabilities(rawValue: 1 << 2)
    /// `makeDirectory` is supported.
    public static let makeDirectory = ProviderCapabilities(rawValue: 1 << 3)
    /// `watch` returns a stream.
    public static let watch = ProviderCapabilities(rawValue: 1 << 4)
    /// `read` honours a byte range.
    public static let randomAccess = ProviderCapabilities(rawValue: 1 << 5)
    /// The provider conforms to ``TrashingProvider`` (items can be moved to a Trash and put back).
    public static let trash = ProviderCapabilities(rawValue: 1 << 6)
    /// The provider conforms to ``NativeCopyingProvider`` (copies inside itself without streaming).
    public static let nativeCopy = ProviderCapabilities(rawValue: 1 << 7)
    /// `move` is not atomic: it copies, then deletes the source (S3 has no rename). A failure
    /// mid-way can leave both copies, never none. The UI should say so before big moves.
    public static let moveIsCopy = ProviderCapabilities(rawValue: 1 << 8)
    /// The provider conforms to ``AnnotatingProvider`` (it attaches notes, e.g. warnings, to items).
    public static let annotations = ProviderCapabilities(rawValue: 1 << 9)

    /// A fully writable file system.
    public static let readWrite: ProviderCapabilities = [.write, .move, .delete, .makeDirectory]
}

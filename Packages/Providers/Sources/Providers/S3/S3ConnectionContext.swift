import Connections

/// Everything an S3 provider needs besides the profile.
public struct S3ConnectionContext: Sendable {
    /// Saved secret access keys.
    public var secrets: any SecretStore
    /// Asks for the secret access key when none is saved or it was rejected.
    public var prompter: any AuthPrompter
    /// Sizes and limits; the defaults suit real services, tests make them small.
    public var tuning: S3Tuning

    /// Creates a context.
    public init(secrets: any SecretStore, prompter: any AuthPrompter, tuning: S3Tuning = S3Tuning()) {
        self.secrets = secrets
        self.prompter = prompter
        self.tuning = tuning
    }
}

/// Sizes used by ``S3Provider``.
public struct S3Tuning: Sendable {
    /// S3's smallest allowed part (except the last one) of a multipart upload.
    public static let minimumPartSize = 5 * 1024 * 1024

    /// Keys per listing request (S3 returns at most 1000).
    public var pageSize: Int
    /// Upload part size. Files up to this size go up in one request; bigger ones in parts.
    /// At least ``minimumPartSize``. Each part is held in memory once.
    public var partSize: Int
    /// Biggest object `CopyObject` may copy (5 GiB on AWS); bigger ones are copied in parts.
    public var singleCopyLimit: Int64
    /// Part size for copying big objects on the server.
    public var copyPartSize: Int64

    /// Creates tuning values.
    public init(
        pageSize: Int = 1000,
        partSize: Int = 8 * 1024 * 1024,
        singleCopyLimit: Int64 = 5 * 1024 * 1024 * 1024,
        copyPartSize: Int64 = 512 * 1024 * 1024
    ) {
        self.pageSize = min(max(1, pageSize), 1000)
        self.partSize = max(Self.minimumPartSize, partSize)
        self.singleCopyLimit = max(1, singleCopyLimit)
        self.copyPartSize = max(Int64(Self.minimumPartSize), copyPartSize)
    }
}

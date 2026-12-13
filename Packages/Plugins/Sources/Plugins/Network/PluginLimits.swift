/// Bounds for a plugin's network use and file system calls (ADR 0019). Tests pass small values.
public struct PluginLimits: Sendable, Equatable {
    /// The longest one file system call (`list` page, `stat`, one `read` chunk…) may take,
    /// all its requests included. Past it the call fails, even if the script never settles.
    public var callTimeout: Duration
    /// The longest one `fetch` may take, redirects included.
    public var fetchTimeout: Duration
    /// Largest response body.
    public var maxResponseBytes: Int
    /// Largest request body.
    public var maxRequestBytes: Int
    /// Most redirects one `fetch` follows.
    public var maxRedirects: Int
    /// Most requests in flight at the same time, per plugin.
    public var maxConcurrentFetches: Int
    /// Bytes asked for per `read` call.
    public var readChunkSize: Int
    /// Largest chunk passed to `writeChunk`.
    public var writeChunkSize: Int
    /// Most entries one folder listing may have.
    public var maxListItems: Int
    /// Most entries one `list` page may have.
    public var maxPageItems: Int

    /// Creates limits; the defaults are the app's.
    public init(
        callTimeout: Duration = .seconds(120),
        fetchTimeout: Duration = .seconds(60),
        maxResponseBytes: Int = 16 << 20,
        maxRequestBytes: Int = 16 << 20,
        maxRedirects: Int = 5,
        maxConcurrentFetches: Int = 8,
        readChunkSize: Int = 1 << 20,
        writeChunkSize: Int = 1 << 20,
        maxListItems: Int = 200_000,
        maxPageItems: Int = 10000
    ) {
        self.callTimeout = callTimeout
        self.fetchTimeout = fetchTimeout
        self.maxResponseBytes = maxResponseBytes
        self.maxRequestBytes = maxRequestBytes
        self.maxRedirects = maxRedirects
        self.maxConcurrentFetches = maxConcurrentFetches
        self.readChunkSize = readChunkSize
        self.writeChunkSize = writeChunkSize
        self.maxListItems = maxListItems
        self.maxPageItems = maxPageItems
    }
}

import Connections
import Foundation

/// Everything a Dropbox provider needs besides the profile.
public struct DropboxConnectionContext: Sendable {
    /// Dropbox's OAuth details with this build's app key (``CloudService/dropbox(appKey:)``).
    public var oauth: OAuthConfiguration
    /// Where the refresh token is kept (the Keychain).
    public var secrets: any SecretStore
    /// Shows the sign-in page; `nil` means never interactive.
    public var browser: (any OAuthBrowser)?
    /// The session for API calls. Tests pass a stubbed one.
    public var http: URLSession
    /// Where the API lives.
    public var endpoints: DropboxEndpoints
    /// Page and chunk sizes, retries.
    public var tuning: DropboxTuning
    /// Waits before a retry. Tests replace it so they don't actually wait.
    public var sleep: @Sendable (Duration) async throws -> Void

    /// Creates a context.
    public init(
        oauth: OAuthConfiguration,
        secrets: any SecretStore,
        browser: (any OAuthBrowser)?,
        http: URLSession = DropboxConnectionContext.defaultSession(),
        endpoints: DropboxEndpoints = .production,
        tuning: DropboxTuning = DropboxTuning(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.oauth = oauth
        self.secrets = secrets
        self.browser = browser
        self.http = http
        self.endpoints = endpoints
        self.tuning = tuning
        self.sleep = sleep
    }

    /// An ephemeral session (nothing cached on disk) with a 60-second request timeout.
    public static func defaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }
}

/// The two Dropbox hosts: one for metadata calls ("RPC"), one for file content.
public struct DropboxEndpoints: Sendable, Hashable {
    /// `https://api.dropboxapi.com/2/` in production.
    public var api: URL
    /// `https://content.dropboxapi.com/2/` in production.
    public var content: URL

    /// Creates endpoints; both URLs end in the API version folder (`/2/`).
    public init(api: URL, content: URL) {
        self.api = api
        self.content = content
    }

    /// The real Dropbox API.
    public static let production = DropboxEndpoints(
        api: URL(string: "https://api.dropboxapi.com/2/") ?? URL(filePath: "/"),
        content: URL(string: "https://content.dropboxapi.com/2/") ?? URL(filePath: "/")
    )
}

/// Sizes and limits of Dropbox requests.
public struct DropboxTuning: Sendable, Hashable {
    /// Dropbox wants upload-session chunks in multiples of 4 MiB (except the last one).
    public static let chunkUnit = 4 * 1024 * 1024

    /// Entries per listing page (Dropbox allows 1…2000).
    public var listLimit: Int
    /// Bytes per upload request. Up to this size a file goes up in one call; above it, in an
    /// upload session. It is also how much of a file is held in memory while writing.
    public var uploadChunkSize: Int
    /// Bytes per download request (reads are ranged, so memory stays bounded).
    public var downloadChunkSize: Int
    /// How often a rate-limited (429/503) request is retried before giving up.
    public var maxRetries: Int
    /// The longest wait between retries, whatever `Retry-After` says.
    public var maxRetryDelay: Duration

    /// Creates tuning; sizes are clamped to what Dropbox accepts.
    public init(
        listLimit: Int = 2000,
        uploadChunkSize: Int = 16 * 1024 * 1024,
        downloadChunkSize: Int = 16 * 1024 * 1024,
        maxRetries: Int = 5,
        maxRetryDelay: Duration = .seconds(60)
    ) {
        self.listLimit = min(max(listLimit, 1), 2000)
        // Rounded down to a multiple of 4 MiB, at most 148 MiB (single uploads stop at 150 MB).
        let units = min(max(uploadChunkSize / Self.chunkUnit, 1), 37)
        self.uploadChunkSize = units * Self.chunkUnit
        self.downloadChunkSize = max(downloadChunkSize, 64 * 1024)
        self.maxRetries = max(maxRetries, 0)
        self.maxRetryDelay = maxRetryDelay
    }

    /// Tuning without the clamps, so tests can use tiny chunks against a fake server.
    static func unchecked(listLimit: Int, chunkSize: Int, maxRetries: Int = 3) -> DropboxTuning {
        var tuning = DropboxTuning(maxRetries: maxRetries)
        tuning.listLimit = listLimit
        tuning.uploadChunkSize = chunkSize
        tuning.downloadChunkSize = chunkSize
        return tuning
    }
}

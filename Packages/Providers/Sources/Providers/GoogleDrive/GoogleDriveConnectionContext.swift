import Connections
import Foundation

/// Everything a Google Drive provider needs besides the profile.
public struct GoogleDriveConnectionContext: Sendable {
    /// Google's OAuth details with this build's client id (``CloudService/google(clientID:)``).
    public var oauth: OAuthConfiguration
    /// Where the refresh token is kept (the Keychain).
    public var secrets: any SecretStore
    /// Shows the sign-in page; `nil` means never interactive.
    public var browser: (any OAuthBrowser)?
    /// The session for API calls. Tests pass a stubbed one.
    public var http: URLSession
    /// Where the API lives.
    public var endpoints: GoogleDriveEndpoints
    /// Page and chunk sizes, retries, cache lifetime.
    public var tuning: GoogleDriveTuning
    /// Waits before a retry. Tests replace it so they don't actually wait.
    public var sleep: @Sendable (Duration) async throws -> Void

    /// Creates a context.
    public init(
        oauth: OAuthConfiguration,
        secrets: any SecretStore,
        browser: (any OAuthBrowser)?,
        http: URLSession = GoogleDriveConnectionContext.defaultSession(),
        endpoints: GoogleDriveEndpoints = .production,
        tuning: GoogleDriveTuning = GoogleDriveTuning(),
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

/// The two Drive hosts: one for metadata and downloads, one for uploads.
public struct GoogleDriveEndpoints: Sendable, Hashable {
    /// `https://www.googleapis.com/drive/v3/` in production.
    public var api: URL
    /// `https://www.googleapis.com/upload/drive/v3/` in production.
    public var upload: URL

    /// Creates endpoints; both URLs end in the API version folder (`/v3/`).
    public init(api: URL, upload: URL) {
        self.api = api
        self.upload = upload
    }

    /// The real Drive API.
    public static let production = GoogleDriveEndpoints(
        api: URL(string: "https://www.googleapis.com/drive/v3/") ?? URL(filePath: "/"),
        upload: URL(string: "https://www.googleapis.com/upload/drive/v3/") ?? URL(filePath: "/")
    )
}

/// Sizes and limits of Drive requests.
public struct GoogleDriveTuning: Sendable, Hashable {
    /// Resumable uploads take chunks in multiples of 256 KiB (except the last one).
    public static let chunkUnit = 256 * 1024

    /// Items per listing page (Drive allows 1…1000).
    public var pageSize: Int
    /// Bytes per upload request, and how much of a file is held in memory while writing.
    public var uploadChunkSize: Int
    /// Bytes per download request (reads are ranged, so memory stays bounded).
    public var downloadChunkSize: Int
    /// How often a rate-limited request (429, or 403 `rateLimitExceeded`) is retried.
    public var maxRetries: Int
    /// The longest wait between retries, whatever `Retry-After` says.
    public var maxRetryDelay: Duration
    /// How long a folder listing is trusted to resolve paths to ids before it is fetched again.
    /// Changes made through this provider update it right away; this covers changes made elsewhere.
    public var listingLifetime: Duration

    /// Creates tuning; sizes are clamped to what Drive accepts.
    public init(
        pageSize: Int = 1000,
        uploadChunkSize: Int = 8 * 1024 * 1024,
        downloadChunkSize: Int = 16 * 1024 * 1024,
        maxRetries: Int = 5,
        maxRetryDelay: Duration = .seconds(60),
        listingLifetime: Duration = .seconds(30)
    ) {
        self.pageSize = min(max(pageSize, 1), 1000)
        // Rounded down to a multiple of 256 KiB, at least one unit.
        self.uploadChunkSize = max(uploadChunkSize / Self.chunkUnit, 1) * Self.chunkUnit
        self.downloadChunkSize = max(downloadChunkSize, 64 * 1024)
        self.maxRetries = max(maxRetries, 0)
        self.maxRetryDelay = maxRetryDelay
        self.listingLifetime = listingLifetime
    }

    /// Tuning without the clamps, so tests can use tiny pages and chunks against a fake server.
    static func unchecked(pageSize: Int, chunkSize: Int, maxRetries: Int = 3) -> GoogleDriveTuning {
        var tuning = GoogleDriveTuning(maxRetries: maxRetries)
        tuning.pageSize = pageSize
        tuning.uploadChunkSize = chunkSize
        tuning.downloadChunkSize = chunkSize
        return tuning
    }
}

import Foundation

/// Asks GitHub whether a newer release of the app exists. It never downloads or installs anything.
///
/// A plain `Sendable` struct (no shared state), so it can be used from any actor.
public struct UpdateChecker: Sendable {
    private let repository: String
    private let currentVersion: String
    private let session: URLSession
    private let apiBase: URL
    private let timeout: TimeInterval

    /// Creates a checker.
    /// - Parameters:
    ///   - repository: `owner/name` of the GitHub repository that publishes releases.
    ///   - currentVersion: the running app's `CFBundleShortVersionString`.
    ///   - session: the URL session to use (tests pass one backed by a `URLProtocol` stub).
    ///   - apiBase: GitHub's API root; replaced in tests.
    ///   - timeout: seconds before the request gives up.
    public init(
        repository: String,
        currentVersion: String,
        session: URLSession = .shared,
        apiBase: URL = URL(string: "https://api.github.com") ?? URL(filePath: "/"),
        timeout: TimeInterval = 10
    ) {
        self.repository = repository
        self.currentVersion = currentVersion
        self.session = session
        self.apiBase = apiBase
        self.timeout = timeout
    }

    /// Fetches the latest release and compares it with the running version.
    public func check() async throws -> UpdateCheckResult {
        guard let current = AppVersion(currentVersion) else { throw UpdateError.invalidCurrentVersion(currentVersion) }
        let release = try await fetchLatest()
        guard let latest = AppVersion(release.tagName), !release.draft else { throw UpdateError.invalidResponse }
        // The "latest" endpoint skips pre-releases, but a stray one must never be offered to stable users.
        if release.prerelease, !current.isPreRelease {
            return .upToDate(current: currentVersion)
        }
        return latest > current
            ? .available(current: currentVersion, release: release)
            : .upToDate(current: currentVersion)
    }

    /// `true` when `repository` looks like `owner/name` with only characters GitHub allows.
    private static func isValid(repository: String) -> Bool {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return parts.count == 2 && parts.allSatisfy {
            // "." and ".." are legal characters but would escape the path when the URL is built.
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(allowed.contains)
        }
    }

    private func fetchLatest() async throws -> GitHubRelease {
        guard Self.isValid(repository: repository) else { throw UpdateError.invalidRepository(repository) }
        let url = apiBase.appending(path: "repos/\(repository)/releases/latest")
        let (data, response) = try await load(request(for: url))
        try Self.validate(response)
        do {
            return try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw UpdateError.invalidResponse
        }
    }

    private func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Generic on purpose: no app version, no machine details.
        request.setValue("DualPane-Updater", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw UpdateError.network(reason: error.localizedDescription)
        }
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
        switch http.statusCode {
        case 200 ..< 300: return
        case 404: throw UpdateError.noReleases
        case 403, 429: throw UpdateError.rateLimited
        default: throw UpdateError.httpStatus(http.statusCode)
        }
    }
}

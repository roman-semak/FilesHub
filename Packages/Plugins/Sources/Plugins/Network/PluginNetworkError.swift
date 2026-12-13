import Foundation

/// Why `dualpane.fetch` refused or failed a request. The script gets it as a rejected promise with
/// ``code`` as the error's `code`. Messages name hosts and secret ids at most, never full URLs,
/// header values or secrets.
public enum PluginNetworkError: Error, Sendable, Equatable, LocalizedError {
    /// The URL can't be parsed.
    case invalidURL
    /// Not `https`.
    case insecureScheme(String)
    /// The URL has a user name or password in it.
    case credentialsInURL
    /// The host (and port) isn't in the manifest's `hosts`.
    case hostNotAllowed(String)
    /// More redirects than allowed.
    case tooManyRedirects
    /// The method, a header or the body can't be used; the reason is attached.
    case invalidRequest(String)
    /// The body is larger than allowed.
    case requestTooLarge(Int)
    /// The response is larger than allowed.
    case responseTooLarge(Int)
    /// `{{secret:…}}` names a secret the manifest doesn't declare.
    case undeclaredSecret(String)
    /// The secret may not be sent to this host.
    case secretNotAllowed(secret: String, host: String)
    /// The user hasn't entered the secret yet.
    case secretMissing(String)
    /// `{{secret:…}}` in the URL (URLs end up in server logs and redirects).
    case secretInURL
    /// Too many requests at the same time.
    case tooManyRequests
    /// `fetch` was called outside a file system call, or the plugin has no `network` permission.
    case notAllowedNow
    /// The request took longer than allowed.
    case timedOut
    /// The call that started the request was cancelled.
    case cancelled
    /// The app gives plugins no network.
    case unavailable
    /// The connection failed; the system's description is attached.
    case transport(String)

    /// The `code` the script sees.
    public var code: String {
        switch self {
        case .invalidURL, .insecureScheme, .credentialsInURL, .hostNotAllowed, .tooManyRedirects, .secretInURL:
            "notAllowed"
        case .invalidRequest, .undeclaredSecret, .secretNotAllowed: "invalidRequest"
        case .requestTooLarge, .responseTooLarge: "tooLarge"
        case .secretMissing: "secretMissing"
        case .tooManyRequests, .notAllowedNow, .unavailable: "unavailable"
        case .timedOut: "timedOut"
        case .cancelled: "cancelled"
        case .transport: "network"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL: String(localized: "The URL isn’t valid.", bundle: .module)
        case let .insecureScheme(scheme):
            String(localized: "Only HTTPS is allowed, not “\(scheme)”.", bundle: .module)
        case .credentialsInURL: String(localized: "URLs may not contain a user name or password.", bundle: .module)
        case let .hostNotAllowed(host):
            String(localized: "“\(host)” isn’t one of the plugin’s hosts.", bundle: .module)
        case .tooManyRedirects: String(localized: "Too many redirects.", bundle: .module)
        case let .invalidRequest(reason): String(localized: "Invalid request: \(reason)", bundle: .module)
        case let .requestTooLarge(limit), let .responseTooLarge(limit):
            String(localized: "The data is larger than \(limit.formatted(.byteCount(style: .file))).", bundle: .module)
        default: detailDescription
        }
    }

    private var detailDescription: String {
        switch self {
        case let .undeclaredSecret(id):
            String(localized: "The secret “\(id)” isn’t declared in manifest.json.", bundle: .module)
        case let .secretNotAllowed(secret, host):
            String(localized: "The secret “\(secret)” may not be sent to “\(host)”.", bundle: .module)
        case let .secretMissing(id):
            String(localized: "The secret “\(id)” isn’t set. Enter it in Settings ▸ Plugins.", bundle: .module)
        case .secretInURL: String(localized: "Secrets can’t be used in URLs.", bundle: .module)
        case .tooManyRequests: String(localized: "Too many requests at the same time.", bundle: .module)
        case .notAllowedNow:
            String(
                localized: "Network requests are only allowed while DualPane uses the plugin’s file system.",
                bundle: .module
            )
        case .timedOut: String(localized: "The request timed out.", bundle: .module)
        case .cancelled: String(localized: "The request was cancelled.", bundle: .module)
        case .unavailable: String(localized: "Network access isn’t available to plugins.", bundle: .module)
        case let .transport(reason): String(localized: "The connection failed: \(reason)", bundle: .module)
        default: ""
        }
    }
}

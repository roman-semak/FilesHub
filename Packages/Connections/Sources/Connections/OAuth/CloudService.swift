import Foundation

/// The OAuth details of the cloud services DualPane supports (ADR 0013).
public enum CloudService {
    /// This build's client ids, from `Secrets.xcconfig` through Info.plist. Empty means "not set up",
    /// and that service's connection kind is hidden.
    public struct ClientIDs: Sendable, Hashable {
        /// Google OAuth client id (iOS/macOS type, so it has a reversed-id URL scheme).
        public var google: String?
        /// Dropbox app key.
        public var dropbox: String?

        /// Creates client ids; blank values count as missing.
        public init(google: String?, dropbox: String?) {
            self.google = google.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            self.dropbox = dropbox.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }

        /// Reads `DualPaneGoogleClientID` and `DualPaneDropboxAppKey` from an Info.plist dictionary.
        public init(infoDictionary: [String: Any]?) {
            self.init(
                google: infoDictionary?["DualPaneGoogleClientID"] as? String,
                dropbox: infoDictionary?["DualPaneDropboxAppKey"] as? String
            )
        }

        /// Whether this build can sign in to `kind`.
        public func supports(_ kind: ConnectionKind) -> Bool {
            configuration(for: kind) != nil
        }

        /// The OAuth configuration for a cloud kind, or `nil` without a client id (or for other kinds).
        public func configuration(for kind: ConnectionKind) -> OAuthConfiguration? {
            switch kind {
            case .googleDrive: google.flatMap(CloudService.google)
            case .dropbox: dropbox.flatMap(CloudService.dropbox)
            default: nil
            }
        }
    }

    /// Google Drive. The redirect uses the client id reversed as a URL scheme, which Google gives
    /// iOS/macOS clients; `access_type=offline` + `prompt=consent` make it return a refresh token.
    /// The full `drive` scope is "restricted": until Google verifies the app, only test users can sign in.
    public static func google(clientID: String) -> OAuthConfiguration? {
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix),
              let redirect =
              URL(string: "com.googleusercontent.apps.\(clientID.dropLast(suffix.count)):/oauth2redirect"),
              let authorize = URL(string: "https://accounts.google.com/o/oauth2/v2/auth"),
              let token = URL(string: "https://oauth2.googleapis.com/token")
        else { return nil }
        return OAuthConfiguration(
            authorizationEndpoint: authorize, tokenEndpoint: token, clientID: clientID, redirectURI: redirect,
            scopes: ["https://www.googleapis.com/auth/drive", "email"],
            extraParameters: ["access_type": "offline", "prompt": "consent"]
        )
    }

    /// Dropbox, with a short-lived access token and a long-lived refresh token (`token_access_type=offline`).
    public static func dropbox(appKey: String) -> OAuthConfiguration? {
        guard let redirect = URL(string: "dualpane://oauth"),
              let authorize = URL(string: "https://www.dropbox.com/oauth2/authorize"),
              let token = URL(string: "https://api.dropboxapi.com/oauth2/token")
        else { return nil }
        return OAuthConfiguration(
            authorizationEndpoint: authorize, tokenEndpoint: token, clientID: appKey, redirectURI: redirect,
            scopes: [
                "account_info.read", "files.metadata.read", "files.metadata.write",
                "files.content.read", "files.content.write",
            ],
            extraParameters: ["token_access_type": "offline"]
        )
    }
}

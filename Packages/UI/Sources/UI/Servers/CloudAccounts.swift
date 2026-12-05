import Connections

/// Signing in to cloud services (Google Drive, Dropbox) for the server editor. The app implements
/// it with `OAuthSession`, its browser sheet and the Keychain, so the UI never sees a provider or a token.
@MainActor
public protocol CloudAccounts: AnyObject {
    /// Whether this build has a client id for `kind` (see `Config/Secrets.xcconfig`).
    /// Always `false` for kinds that aren't cloud services.
    func isConfigured(_ kind: ConnectionKind) -> Bool
    /// Whether a sign-in (refresh token) is saved for the profile.
    func isSignedIn(_ profile: ConnectionProfile) async -> Bool
    /// Shows the service's sign-in page and saves the result.
    /// Throws `OAuthError.cancelled` when the user closes the page.
    func signIn(_ profile: ConnectionProfile) async throws
    /// Forgets the saved sign-in.
    func signOut(_ profile: ConnectionProfile) async throws
}

import Connections
import UI

/// Cloud sign-in for the server editor: `OAuthSession` with this build's client ids, the shared
/// browser sheet and the Keychain. The provider later finds the same refresh token under the profile id.
@MainActor
final class CloudSignIn: CloudAccounts {
    private let clientIDs: CloudService.ClientIDs
    private let secrets: any SecretStore
    private let browser: any OAuthBrowser

    init(clientIDs: CloudService.ClientIDs, secrets: any SecretStore, browser: any OAuthBrowser) {
        self.clientIDs = clientIDs
        self.secrets = secrets
        self.browser = browser
    }

    func isConfigured(_ kind: ConnectionKind) -> Bool {
        clientIDs.supports(kind)
    }

    func isSignedIn(_ profile: ConnectionProfile) async -> Bool {
        await (try? secrets.secret(for: tokenKey(profile))) != nil
    }

    func signIn(_ profile: ConnectionProfile) async throws {
        try await session(for: profile).signIn()
    }

    func signOut(_ profile: ConnectionProfile) async throws {
        // Works without a client id too, so a build that lost it can still forget the token.
        try await secrets.removeSecret(for: tokenKey(profile))
    }

    private func session(for profile: ConnectionProfile) throws -> OAuthSession {
        guard let configuration = clientIDs.configuration(for: profile.kind) else { throw OAuthError.notConfigured }
        return OAuthSession(configuration: configuration, profileID: profile.id, secrets: secrets, browser: browser)
    }

    private func tokenKey(_ profile: ConnectionProfile) -> SecretKey {
        SecretKey(profileID: profile.id, kind: .oauthToken)
    }
}

import Connections
import Foundation

/// Kinds on offer, typed secrets and cloud sign-in: what the server editor needs beyond saving.
public extension ServersModel {
    /// The protocols offered for a new server: every kind except cloud services this build
    /// has no client id for.
    var newServerKinds: [ConnectionKind] {
        ConnectionKind.pickerOrder.filter { !$0.isCloud || isConfigured($0) }
    }

    /// Whether this build can sign in to `kind`. Non-cloud kinds need nothing and are always ready.
    func isConfigured(_ kind: ConnectionKind) -> Bool {
        !kind.isCloud || cloud?.isConfigured(kind) == true
    }

    // MARK: Secrets

    /// Saves a password or secret access key the user typed into the editor in the Keychain.
    /// The secret kind follows the profile's login: S3 keys are `secretAccessKey`, everything else `password`.
    func storeSecret(_ secret: String, for profile: ConnectionProfile) async throws {
        guard let key = Self.typedSecretKey(for: profile) else { return }
        try await secrets.setSecret(secret, for: key)
    }

    /// Whether the Keychain already holds the secret the editor would ask for.
    func hasSavedSecret(for profile: ConnectionProfile) async -> Bool {
        guard let key = Self.typedSecretKey(for: profile) else { return false }
        return await (try? secrets.secret(for: key)) != nil
    }

    /// Forgets the secrets and sign-ins of a new server that was never saved (the editor was cancelled).
    func discardUnsaved(_ profileID: ConnectionProfile.ID) async {
        guard !profiles.contains(where: { $0.id == profileID }) else { return }
        do {
            try await secrets.removeSecrets(of: profileID)
        } catch {
            Self.logger.error("Removing secrets failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The Keychain key of the secret typed into the editor, or `nil` if the login takes none there.
    internal static func typedSecretKey(for profile: ConnectionProfile) -> SecretKey? {
        switch profile.auth {
        case .password: SecretKey(profileID: profile.id, kind: .password)
        case .accessKey: SecretKey(profileID: profile.id, kind: .secretAccessKey)
        case .privateKey, .sshConfig, .oauth: nil
        }
    }

    // MARK: Cloud sign-in

    /// Whether the profile has a saved sign-in.
    func isSignedIn(_ profile: ConnectionProfile) async -> Bool {
        await cloud?.isSignedIn(profile) ?? false
    }

    /// Signs in through the browser. A live connection is closed, so it picks up the new account.
    func signIn(_ profile: ConnectionProfile) async throws {
        guard let cloud, cloud.isConfigured(profile.kind) else { throw OAuthError.notConfigured }
        try await cloud.signIn(profile)
        await connector.close(profile.id)
    }

    /// Forgets the sign-in and closes the live connection.
    func signOut(_ profile: ConnectionProfile) async throws {
        await connector.close(profile.id)
        try await cloud?.signOut(profile)
    }
}

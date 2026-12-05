import Connections
import os

/// Decides whether to trust the server's SSH host key: saved keys first, then the user.
struct HostKeyCheck: Sendable {
    private static let logger = Logger(subsystem: "app.dualpane", category: "sftp")

    let host: String
    let port: Int
    let profile: ConnectionProfile
    let hostKeys: TrustedHostKeyStore
    let prompter: any AuthPrompter
    /// What happened, so a failed connect can say "key changed" instead of "can't connect".
    let outcome = HostKeyOutcome()

    func verify(_ key: HostKey) async -> Bool {
        let status = await hostKeys.status(of: key, host: host, port: port)
        let reason: TrustRequest.Reason
        switch status {
        case .trusted:
            await outcome.set(.accepted)
            return true
        case .revoked:
            await outcome.set(.rejected)
            return false
        case .unknown:
            reason = .unknown
        case let .changed(previous):
            reason = .changed(previousFingerprint: previous)
        }
        let request = TrustRequest(
            profile: profile,
            algorithm: key.algorithm,
            fingerprint: key.fingerprint,
            reason: reason
        )
        switch await prompter.trust(request) {
        case .reject:
            await outcome.set(status == .unknown ? .rejected : .changedAndRejected)
            return false
        case .acceptOnce:
            await outcome.set(.accepted)
            return true
        case .acceptAndSave:
            do {
                try await hostKeys.trust(key, host: host, port: port)
            } catch {
                Self.logger.error("Saving a host key failed: \(error.localizedDescription, privacy: .public)")
            }
            await outcome.set(.accepted)
            return true
        }
    }
}

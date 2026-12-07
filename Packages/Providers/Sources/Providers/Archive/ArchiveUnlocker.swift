import Connections
import Foundation
import os

/// Finds the password of an encrypted archive: the one remembered in the Keychain, if any, then
/// whatever the user types, a few attempts at most.
///
/// Every candidate is checked by actually decrypting an entry (`verify`); only a password that
/// works is returned or remembered. Neither the password nor the archive's name is ever logged.
struct ArchiveUnlocker: Sendable {
    /// Asks the user; without one, an encrypted archive can't be unlocked.
    let prompter: (any ArchivePasswordPrompter)?
    /// Where remembered passwords are kept (the Keychain in the app).
    let secrets: (any SecretStore)?
    /// How many typed passwords are tried before giving up with ``ArchiveError/wrongPassword(name:)``.
    var maxAttempts = 3

    /// Returns a password that `verify` accepts, or `nil` when there is no prompter to ask (and
    /// none remembered): the archive then opens with its encrypted entries locked.
    /// - Parameters:
    ///   - name: the archive's name, shown in the prompt.
    ///   - identity: where the password is remembered, or `nil` to never look it up or save it.
    ///   - verify: throws ``ArchiveError/wrongPassword(name:)`` for a wrong password.
    /// - Throws: `CancellationError` when the user cancels; ``ArchiveError/wrongPassword(name:)``
    ///   after `maxAttempts` wrong passwords.
    func unlock(
        name: String,
        identity: SecretKey?,
        verify: (ArchivePassword) throws -> Void
    ) async throws -> ArchivePassword? {
        if let saved = await savedPassword(identity) {
            if try accepts(saved, verify) {
                Logger.archive.notice("Unlocked an archive with a remembered password")
                return saved
            }
            // The archive was replaced by another one with the same size and date: forget it.
            await forget(identity)
        }
        guard let prompter else { return nil }
        var failedBefore = false
        for _ in 0 ..< max(1, maxAttempts) {
            try Task.checkCancellation()
            guard let answer = await prompter.archivePassword(for: name, failedBefore: failedBefore) else {
                throw CancellationError()
            }
            let candidate = ArchivePassword(answer.secret)
            if try accepts(candidate, verify) {
                if answer.remember {
                    await remember(answer.secret, identity)
                }
                Logger.archive.notice("Unlocked an archive with a typed password")
                return candidate
            }
            Logger.archive.notice("A wrong archive password was typed")
            failedBefore = true
        }
        throw ArchiveError.wrongPassword(name: name)
    }

    /// `false` for a wrong password; any other error (a damaged archive) is thrown.
    private func accepts(_ password: ArchivePassword, _ verify: (ArchivePassword) throws -> Void) throws -> Bool {
        do {
            try verify(password)
            return true
        } catch ArchiveError.wrongPassword {
            return false
        }
    }

    private func savedPassword(_ identity: SecretKey?) async -> ArchivePassword? {
        guard let identity, let secrets else { return nil }
        do {
            return try await secrets.secret(for: identity).map(ArchivePassword.init)
        } catch {
            // ConnectionsError.keychain describes only the OSStatus, never the secret.
            Logger.archive.error("Keychain read failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func remember(_ secret: String, _ identity: SecretKey?) async {
        guard let identity, let secrets else { return }
        do {
            try await secrets.setSecret(secret, for: identity)
        } catch {
            Logger.archive.error("Keychain write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func forget(_ identity: SecretKey?) async {
        guard let identity, let secrets else { return }
        try? await secrets.removeSecret(for: identity)
    }
}

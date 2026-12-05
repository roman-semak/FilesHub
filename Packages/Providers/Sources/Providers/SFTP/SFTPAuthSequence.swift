import Connections
import Foundation
import NIOSSH

/// Decides what to offer the SSH server next while logging in: keys first, then the password,
/// asking the user (through ``AuthPrompter``) only when needed.
///
/// NIOSSH asks for the next offer after each rejection, so this keeps state between calls.
/// Secrets the user asked to remember are kept in ``pendingSaves`` and written to the
/// ``SecretStore`` by the connector only after the login succeeded.
actor SFTPAuthSequence {
    enum Step: Equatable {
        /// A key file. `explicit` = chosen in the profile (errors are reported, passphrase can be saved).
        case key(path: String, explicit: Bool)
        case password
    }

    private static let maxPasswordPrompts = 3
    private static let maxPassphrasePrompts = 3

    private let profile: ConnectionProfile
    private let user: String
    private let secrets: any SecretStore
    private let prompter: any AuthPrompter
    private let loadKey: @Sendable (String) throws -> PrivateKeyFile
    private var steps: [Step]
    private var passwordPrompts = 0
    private var triedSavedPassword = false
    private var savedPasswordOffered = false

    /// The user cancelled a prompt: stop and report cancellation, not a login failure.
    private(set) var cancelled = false
    /// Why the last explicit key couldn't be used, to report instead of a generic failure.
    private(set) var keyError: RemoteError?
    /// Secrets to save once the login succeeds.
    private(set) var pendingSaves: [SecretKey: String] = [:]

    init(
        profile: ConnectionProfile,
        user: String,
        steps: [Step],
        secrets: any SecretStore,
        prompter: any AuthPrompter,
        loadKey: @escaping @Sendable (String) throws -> PrivateKeyFile = { try PrivateKeyFile(path: $0) }
    ) {
        self.profile = profile
        self.user = user
        self.steps = steps
        self.secrets = secrets
        self.prompter = prompter
        self.loadKey = loadKey
    }

    /// The next offer, or `nil` when there is nothing left to try (or the user cancelled).
    /// Boxed because NIOSSH's offer isn't `Sendable`; it's created here and only handed to NIOSSH.
    func next(allowsPublicKey: Bool, allowsPassword: Bool) async -> UncheckedBox<NIOSSHUserAuthenticationOffer>? {
        while let step = steps.first, !cancelled {
            switch step {
            case let .key(path, explicit):
                steps.removeFirst()
                guard allowsPublicKey, let key = await loadPrivateKey(path, explicit: explicit) else { continue }
                return UncheckedBox(value: NIOSSHUserAuthenticationOffer(
                    username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))
                ))
            case .password:
                guard allowsPassword, let password = await nextPassword() else {
                    steps.removeFirst()
                    continue
                }
                return UncheckedBox(value: NIOSSHUserAuthenticationOffer(
                    username: user, serviceName: "", offer: .password(.init(password: password))
                ))
            }
        }
        return nil
    }

    private func nextPassword() async -> String? {
        let key = SecretKey(profileID: profile.id, kind: .password)
        if !triedSavedPassword {
            triedSavedPassword = true
            if let saved = try? await secrets.secret(for: key) {
                savedPasswordOffered = true
                return saved
            }
        }
        guard passwordPrompts < Self.maxPasswordPrompts else { return nil }
        // Asked again after a rejection (of a typed or a saved password): the UI says "wrong password".
        let failedBefore = passwordPrompts > 0 || savedPasswordOffered
        passwordPrompts += 1
        guard let answer = await prompter.password(for: profile, failedBefore: failedBefore) else {
            cancelled = true
            return nil
        }
        pendingSaves[key] = answer.remember ? answer.secret : nil
        return answer.secret
    }

    private func loadPrivateKey(_ path: String, explicit: Bool) async -> NIOSSHPrivateKey? {
        let file: PrivateKeyFile
        do {
            file = try loadKey(path)
        } catch {
            if explicit {
                keyError = error as? RemoteError
            }
            return nil
        }
        guard file.header.isEncrypted else { return try? file.privateKey(passphrase: nil) }

        let secretKey = SecretKey(profileID: profile.id, kind: .passphrase)
        if explicit, let saved = try? await secrets.secret(for: secretKey),
           let key = try? file.privateKey(passphrase: saved)
        {
            return key
        }
        for attempt in 0 ..< Self.maxPassphrasePrompts {
            guard let answer = await prompter.passphrase(forKeyAt: path, profile: profile, failedBefore: attempt > 0)
            else {
                cancelled = true
                return nil
            }
            if let key = try? file.privateKey(passphrase: answer.secret) {
                if explicit {
                    pendingSaves[secretKey] = answer.remember ? answer.secret : nil
                }
                return key
            }
        }
        return nil
    }
}

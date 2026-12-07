import Connections
import Foundation

/// An ``AuthPrompter`` (and ``ArchivePasswordPrompter``) that answers from scripted queues and
/// records what it was asked.
public actor ScriptedPrompter: AuthPrompter, ArchivePasswordPrompter {
    /// One recorded question.
    public enum Question: Sendable, Hashable {
        /// A password was asked.
        case password(failedBefore: Bool)
        /// A passphrase was asked.
        case passphrase(path: String, failedBefore: Bool)
        /// Trust was asked.
        case trust(TrustRequest)
        /// An archive password was asked.
        case archivePassword(name: String, failedBefore: Bool)
    }

    private var passwords: [SecretAnswer?]
    private var passphrases: [SecretAnswer?]
    private var trustDecisions: [TrustDecision]
    private var archivePasswords: [SecretAnswer?]

    /// Questions in the order they were asked.
    public private(set) var asked: [Question] = []

    /// Creates a prompter. When a queue runs out it answers `nil` / `.reject`.
    public init(
        passwords: [SecretAnswer?] = [],
        passphrases: [SecretAnswer?] = [],
        trust: [TrustDecision] = [],
        archivePasswords: [SecretAnswer?] = []
    ) {
        self.passwords = passwords
        self.passphrases = passphrases
        trustDecisions = trust
        self.archivePasswords = archivePasswords
    }

    public func password(for _: ConnectionProfile, failedBefore: Bool) async -> SecretAnswer? {
        asked.append(.password(failedBefore: failedBefore))
        return passwords.isEmpty ? nil : passwords.removeFirst()
    }

    public func passphrase(
        forKeyAt path: String,
        profile _: ConnectionProfile,
        failedBefore: Bool
    ) async -> SecretAnswer? {
        asked.append(.passphrase(path: path, failedBefore: failedBefore))
        return passphrases.isEmpty ? nil : passphrases.removeFirst()
    }

    public func trust(_ request: TrustRequest) async -> TrustDecision {
        asked.append(.trust(request))
        return trustDecisions.isEmpty ? .reject : trustDecisions.removeFirst()
    }

    public func archivePassword(for archiveName: String, failedBefore: Bool) async -> SecretAnswer? {
        asked.append(.archivePassword(name: archiveName, failedBefore: failedBefore))
        return archivePasswords.isEmpty ? nil : archivePasswords.removeFirst()
    }
}

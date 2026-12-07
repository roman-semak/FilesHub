import Connections
import Foundation
import Observation

/// A question waiting for the user.
public struct AuthQuestion: Identifiable {
    /// What is asked.
    public enum Kind {
        /// Login password.
        case password(failedBefore: Bool)
        /// Passphrase of the key file at `path`.
        case passphrase(path: String, failedBefore: Bool)
        /// Whether to trust a server identity.
        case trust(TrustRequest)
        /// Password of the encrypted archive named `name`.
        case archivePassword(name: String, failedBefore: Bool)
    }

    public let id = UUID()
    /// The server being connected; `nil` for an archive password.
    public let profile: ConnectionProfile?
    /// What is asked.
    public let kind: Kind
}

/// Shows connection questions (password, key passphrase, server identity) and archive passwords
/// as sheets and returns the user's answers to the provider that asked. Questions are shown one at
/// a time, in order.
///
/// It's a `@MainActor` class implementing the `Sendable` ``AuthPrompter`` protocol: main-actor
/// classes are `Sendable`, and their `async` methods satisfy the protocol's `async` requirements
/// (callers from other threads simply hop to the main actor).
@MainActor
@Observable
public final class AuthPromptCenter: AuthPrompter, ArchivePasswordPrompter {
    /// A question waiting for the user.
    public typealias Question = AuthQuestion

    private enum Reply {
        case secret(SecretAnswer?)
        case trust(TrustDecision)
    }

    /// The question on screen, if any.
    public private(set) var current: Question?
    @ObservationIgnored private var waiting: [(Question, CheckedContinuation<Reply, Never>)] = []

    /// Creates a center.
    public init() {}

    // MARK: AuthPrompter

    public func password(for profile: ConnectionProfile, failedBefore: Bool) async -> SecretAnswer? {
        guard case let .secret(answer) = await ask(Question(
            profile: profile,
            kind: .password(failedBefore: failedBefore)
        ))
        else { return nil }
        return answer
    }

    public func passphrase(
        forKeyAt path: String,
        profile: ConnectionProfile,
        failedBefore: Bool
    ) async -> SecretAnswer? {
        let question = Question(profile: profile, kind: .passphrase(path: path, failedBefore: failedBefore))
        guard case let .secret(answer) = await ask(question) else { return nil }
        return answer
    }

    public func trust(_ request: TrustRequest) async -> TrustDecision {
        guard case let .trust(decision) = await ask(Question(profile: request.profile, kind: .trust(request))) else {
            return .reject
        }
        return decision
    }

    // MARK: ArchivePasswordPrompter

    public func archivePassword(for archiveName: String, failedBefore: Bool) async -> SecretAnswer? {
        let question = Question(profile: nil, kind: .archivePassword(name: archiveName, failedBefore: failedBefore))
        guard case let .secret(answer) = await ask(question) else { return nil }
        return answer
    }

    // MARK: Answers from the sheets

    /// Answers the current password/passphrase question; `nil` = Cancel.
    public func answer(_ id: Question.ID, secret: SecretAnswer?) {
        reply(id, .secret(secret))
    }

    /// Answers the current trust question.
    public func answer(_ id: Question.ID, trust decision: TrustDecision) {
        reply(id, .trust(decision))
    }

    private func ask(_ question: Question) async -> Reply {
        await withCheckedContinuation { continuation in
            waiting.append((question, continuation))
            if current == nil {
                current = question
            }
        }
    }

    private func reply(_ id: Question.ID, _ reply: Reply) {
        guard let index = waiting.firstIndex(where: { $0.0.id == id }) else { return }
        let (_, continuation) = waiting.remove(at: index)
        current = waiting.first?.0
        continuation.resume(returning: reply)
    }
}

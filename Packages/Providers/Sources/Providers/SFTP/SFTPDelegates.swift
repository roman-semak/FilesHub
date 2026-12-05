import Citadel
import Connections
import NIOCore
import NIOSSH

/// NIOSSH asks for login offers through a callback with a promise (SwiftNIO's pre-async style).
/// This bridges it to ``SFTPAuthSequence``'s async API: start a `Task`, fulfil the promise when done.
final class SFTPAuthDelegate: NIOSSHClientUserAuthenticationDelegate, Sendable {
    private let sequence: SFTPAuthSequence

    init(sequence: SFTPAuthSequence) {
        self.sequence = sequence
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        let sequence = sequence
        let allowsPublicKey = availableMethods.contains(.publicKey)
        let allowsPassword = availableMethods.contains(.password)
        // NIOSSH's offer and promise types aren't Sendable; each is used by exactly one task here.
        let promise = UncheckedBox(value: nextChallengePromise)
        Task {
            if let offer = await sequence.next(allowsPublicKey: allowsPublicKey, allowsPassword: allowsPassword) {
                promise.value.succeed(offer.value)
            } else {
                promise.value.fail(SSHClientError.allAuthenticationOptionsFailed)
            }
        }
    }
}

/// What happened to the server's host key during one connection attempt.
actor HostKeyOutcome {
    enum Value: Equatable {
        case pending, accepted, rejected, changedAndRejected
    }

    private(set) var value: Value = .pending

    func set(_ newValue: Value) {
        value = newValue
    }
}

/// Checks the server's host key with a `@Sendable` async closure; same promise bridging as above.
final class SFTPHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, Sendable {
    struct Rejected: Error {}

    private let check: @Sendable (HostKey) async -> Bool

    init(check: @escaping @Sendable (HostKey) async -> Bool) {
        self.check = check
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        guard let key = HostKey(openSSH: String(openSSHPublicKey: hostKey)) else {
            validationCompletePromise.fail(Rejected())
            return
        }
        let check = check
        Task {
            if await check(key) {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(Rejected())
            }
        }
    }
}

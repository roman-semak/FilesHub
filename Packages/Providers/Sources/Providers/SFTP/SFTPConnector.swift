import Citadel
import Connections
import Foundation
import NIOCore
import os

/// Opens one SSH connection with an SFTP channel for a profile: resolves `~/.ssh/config`,
/// verifies the host key, logs in, and saves secrets the user asked to remember.
struct SFTPConnector: Sendable {
    /// Where to connect, after `~/.ssh/config` was applied.
    struct Target: Sendable, Equatable {
        var host: String
        var port: Int
        var user: String
        var steps: [SFTPAuthSequence.Step]
    }

    /// A live connection. The `SSHClient` is boxed (it isn't `Sendable`; see ``UncheckedBox``).
    struct Session: Sendable {
        let ssh: UncheckedBox<SSHClient>
        let sftp: SFTPClient

        func close() async {
            try? await sftp.close()
            try? await ssh.value.close()
        }
    }

    private static let logger = Logger(subsystem: "app.dualpane", category: "sftp")

    let profile: ConnectionProfile
    let context: SFTPConnectionContext

    /// Applies the profile over `~/.ssh/config`: the profile's own host/port/user win.
    static func target(for profile: ConnectionProfile, context: SFTPConnectionContext) -> Target {
        let config = context.sshConfig.resolve(profile.host, environment: context.environment)
        let steps: [SFTPAuthSequence.Step] = switch profile.auth {
        // Access keys and OAuth aren't SFTP logins (profile validation refuses them); a password
        // prompt is the safe fallback if one slips through.
        case .password, .accessKey, .oauth:
            [.password]
        case let .privateKey(path):
            [
                .key(
                    path: SSHConfig.expand(path, host: config.hostName, user: nil, context.environment),
                    explicit: true
                ),
                .password,
            ]
        case .sshConfig:
            identityFiles(config, environment: context.environment)
                .map { .key(path: $0, explicit: false) } + [.password]
        }
        return Target(
            host: config.hostName,
            port: profile.port ?? config.port ?? 22,
            user: profile.user ?? config.user ?? context.environment.localUser,
            steps: steps
        )
    }

    /// Keys from the config; if none, OpenSSH's default key names (unless `IdentitiesOnly`).
    private static func identityFiles(_ config: SSHHostConfig, environment: SSHConfig.Environment) -> [String] {
        let candidates = config.identityFiles.isEmpty && !config.identitiesOnly
            ? ["id_ed25519", "id_rsa"].map { "\(environment.home)/.ssh/\($0)" }
            : config.identityFiles
        return candidates.filter { FileManager.default.isReadableFile(atPath: $0) }
    }

    func connect() async throws -> Session {
        let target = Self.target(for: profile, context: context)
        let auth = SFTPAuthSequence(
            profile: profile, user: target.user, steps: target.steps,
            secrets: context.secrets, prompter: context.prompter
        )
        let check = HostKeyCheck(
            host: target.host, port: target.port, profile: profile,
            hostKeys: context.hostKeys, prompter: context.prompter
        )
        let outcome = check.outcome
        let hostKeyDelegate = SFTPHostKeyDelegate { key in await check.verify(key) }

        let ssh: SSHClient
        do {
            ssh = try await SSHClient.connect(
                host: target.host,
                port: target.port,
                authenticationMethod: .custom(SFTPAuthDelegate(sequence: auth)),
                hostKeyValidator: .custom(hostKeyDelegate),
                reconnect: .never,
                connectTimeout: .milliseconds(context.connectTimeout.milliseconds)
            )
        } catch {
            throw await Self.connectError(error, auth: auth, outcome: outcome)
        }
        let box = UncheckedBox(value: ssh)
        let sftp: SFTPClient
        do {
            sftp = try await ssh.openSFTP()
        } catch {
            try? await box.value.close()
            throw RemoteError.protocolError("SFTP subsystem unavailable")
        }
        for (key, secret) in await auth.pendingSaves {
            do {
                try await context.secrets.setSecret(secret, for: key)
            } catch {
                Self.logger
                    .error("Saving a secret to the Keychain failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        Self.logger.info("Connected profile \(profile.id.uuidString, privacy: .public)")
        return Session(ssh: box, sftp: sftp)
    }

    // MARK: Errors

    private static func connectError(
        _ error: any Error,
        auth: SFTPAuthSequence,
        outcome: HostKeyOutcome
    ) async -> any Error {
        if error is CancellationError {
            return error
        }
        if await auth.cancelled {
            return RemoteError.cancelledByUser
        }
        switch await outcome.value {
        case .changedAndRejected: return RemoteError.hostKeyChanged
        case .rejected: return RemoteError.serverNotTrusted
        case .pending, .accepted: break
        }
        if let error = error as? SSHClientError, case .allAuthenticationOptionsFailed = error {
            return await auth.keyError ?? RemoteError.authenticationFailed
        }
        if error is SFTPHostKeyDelegate.Rejected {
            return RemoteError.serverNotTrusted
        }
        return RemoteError.unreachable(String(describing: error))
    }
}

private extension Duration {
    var milliseconds: Int64 {
        let (seconds, attoseconds) = components
        return seconds * 1000 + attoseconds / 1_000_000_000_000_000
    }
}

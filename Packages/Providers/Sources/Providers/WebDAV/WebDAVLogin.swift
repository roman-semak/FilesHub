import Connections
import Core
import Foundation
import os

/// Logs in to a WebDAV server: password from the Keychain or asked (3 tries on 401), and an
/// untrusted certificate shown to the user before any password is sent (TLS comes first).
struct WebDAVLogin {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "webdav")
    private static let maxPrompts = 3

    let profile: ConnectionProfile
    let context: WebDAVConnectionContext

    /// What the login has learned so far.
    private struct Attempt {
        var credentials: WebDAVCredentials
        var toSave: String?
        var prompts = 0
        var pins = Set<String>()
        var trustQuestions = 0
    }

    func run() async throws -> WebDAVClient {
        let passwordKey = SecretKey(profileID: profile.id, kind: .password)
        var attempt = Attempt(credentials: WebDAVCredentials(user: profile.user, password: nil))
        if profile.user != nil {
            attempt.credentials.password = try? await context.secrets.secret(for: passwordKey)
        }
        while true {
            // A fresh session per attempt: the old one may have cached the rejected password.
            let client = WebDAVClient(
                profile: profile, credentials: attempt.credentials, context: context, pins: attempt.pins
            )
            do {
                try await probe(client)
                if let toSave = attempt.toSave {
                    await save(toSave, passwordKey)
                }
                return client
            } catch let failure as WebDAVFailure {
                client.invalidate()
                try await recover(from: failure, &attempt)
            } catch {
                client.invalidate()
                throw error
            }
        }
    }

    /// Asks the user what the failure needs (password, trust), or throws when it can't be fixed.
    private func recover(from failure: WebDAVFailure, _ attempt: inout Attempt) async throws {
        switch failure {
        case .status(401) where profile.user != nil && attempt.prompts < Self.maxPrompts:
            let failedBefore = attempt.prompts > 0 || attempt.credentials.password != nil
            guard let answer = await context.prompter.password(for: profile, failedBefore: failedBefore) else {
                throw RemoteError.cancelledByUser
            }
            attempt.prompts += 1
            attempt.credentials.password = answer.secret
            attempt.toSave = answer.remember ? answer.secret : nil
        case let .untrustedCertificate(rejected) where attempt.trustQuestions < 2:
            attempt.trustQuestions += 1
            try await attempt.pins.insert(askTrust(rejected))
        default:
            throw Self.connectionError(failure)
        }
    }

    private static func connectionError(_ failure: WebDAVFailure) -> RemoteError {
        switch failure {
        case .status(401): .authenticationFailed
        case .untrustedCertificate: .serverNotTrusted
        case let .status(code): .serverFailure("HTTP \(code)")
        case let .transport(error): .unreachable(error.localizedDescription)
        case let .malformed(message): .protocolError(message)
        case .misplaced: .protocolError("misplaced")
        }
    }

    /// A `PROPFIND` of the start folder: needs the login, and proves the server speaks WebDAV.
    private func probe(_ client: WebDAVClient) async throws {
        let start = profile.startPath.flatMap { try? VFSPath($0) } ?? .root
        let (data, response) = try await client.send(
            "PROPFIND", client.url(start, folder: true), headers: ["Depth": "0", "Content-Type": "application/xml"],
            body: WebDAVProvider.propfindBody
        )
        guard response.statusCode == 207, PropfindParser.parse(data, base: client.base) != nil else {
            throw WebDAVFailure.malformed("not a WebDAV server")
        }
    }

    /// Asks whether to trust the certificate; returns its pin when accepted.
    private func askTrust(_ rejected: RejectedCertificate) async throws -> String {
        let saved = await context.certificates.entry(host: rejected.host, port: rejected.port)
        let reason: TrustRequest.Reason = if rejected.pinMismatch, let saved {
            .changed(previousFingerprint: saved.certificateFingerprint)
        } else {
            .untrusted(details: String(localized: "The certificate isn’t trusted by macOS.", bundle: .module))
        }
        let request = TrustRequest(
            profile: profile, algorithm: "X.509", fingerprint: rejected.certificate.fingerprint, reason: reason
        )
        switch await context.prompter.trust(request) {
        case .reject:
            throw rejected.pinMismatch ? RemoteError.hostKeyChanged : RemoteError.serverNotTrusted
        case .acceptOnce:
            return rejected.certificate.publicKeyPin
        case .acceptAndSave:
            let entry = TrustedCertificateStore.Entry(
                certificateFingerprint: rejected.certificate.fingerprint,
                publicKeyPin: rejected.certificate.publicKeyPin
            )
            do {
                try await context.certificates.trust(entry, host: rejected.host, port: rejected.port)
            } catch {
                Self.logger.error("Saving a certificate failed: \(error.localizedDescription, privacy: .public)")
            }
            return rejected.certificate.publicKeyPin
        }
    }

    private func save(_ password: String, _ key: SecretKey) async {
        do {
            try await context.secrets.setSecret(password, for: key)
        } catch {
            Self.logger
                .error("Saving a password to the Keychain failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

import CCurl
import Connections
import Core
import Foundation
import os

/// Logs in once per provider: finds the password (Keychain, else the user), checks the TLS
/// certificate (system trust, else a pin the user accepted), and returns a ready ``FTPServer``.
struct FTPLogin: Sendable {
    private static let logger = Logger(subsystem: "app.dualpane", category: "ftp")
    private static let maxPasswordPrompts = 3

    let profile: ConnectionProfile
    let context: FTPConnectionContext

    func baseServer() async -> FTPServer {
        let security: FTPServer.Security = switch profile.kind {
        case .ftps: .explicit
        case .ftpsImplicit: .implicit
        case .ftp, .sftp: .none
        }
        let pin = security == .none ? nil
            : await context.certificates.entry(host: profile.host, port: profile.effectivePort)?.publicKeyPin
        return FTPServer(
            host: profile.host, port: profile.effectivePort, user: profile.user,
            security: security, pinnedKey: pin, connectTimeout: context.connectTimeout
        )
    }

    func run(pool: FTPConnectionPool) async throws -> FTPServer {
        var server = await baseServer()
        let passwordKey = SecretKey(profileID: profile.id, kind: .password)
        var toSave: String?
        var prompts = 0
        var usedSaved = false
        if profile.user != nil {
            if let saved = try? await context.secrets.secret(for: passwordKey) {
                server.password = saved
                usedSaved = true
            } else {
                (server.password, toSave) = try await askPassword(failedBefore: false)
                prompts += 1
            }
        }
        while true {
            do {
                _ = try await pool.with { try await $0.commands(server, ["NOOP"]) }
                break
            } catch let failure as FTPFailure where failure.isLoginDenied && profile.user != nil {
                guard prompts < Self.maxPasswordPrompts else { throw RemoteError.authenticationFailed }
                (server.password, toSave) = try await askPassword(failedBefore: prompts > 0 || usedSaved)
                prompts += 1
            } catch let failure as FTPFailure where failure.isUntrustedCertificate || failure.isPinMismatch {
                server.pinnedKey = try await trustCertificate(server, failure: failure)
            }
        }
        if let toSave {
            do {
                try await context.secrets.setSecret(toSave, for: passwordKey)
            } catch {
                Self.logger
                    .error("Saving a password to the Keychain failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return server
    }

    /// Returns (password, password to save if "remember" was ticked).
    private func askPassword(failedBefore: Bool) async throws -> (String, String?) {
        guard let answer = await context.prompter.password(for: profile, failedBefore: failedBefore) else {
            throw RemoteError.cancelledByUser
        }
        return (answer.secret, answer.remember ? answer.secret : nil)
    }

    /// Fetches the server's certificate without sending the password, asks the user, and returns
    /// the pin to use from now on.
    private func trustCertificate(_ server: FTPServer, failure: FTPFailure) async throws -> String {
        guard let certificate = try await probeCertificate(server) else {
            throw failure.remoteError ?? RemoteError.serverNotTrusted
        }
        let saved = await context.certificates.entry(host: server.host, port: server.port)
        let reason: TrustRequest.Reason = if failure.isPinMismatch, let saved {
            .changed(previousFingerprint: saved.certificateFingerprint)
        } else {
            .untrusted(details: failure.message)
        }
        let request = TrustRequest(
            profile: profile, algorithm: "X.509", fingerprint: certificate.fingerprint, reason: reason
        )
        switch await context.prompter.trust(request) {
        case .reject:
            throw failure.isPinMismatch ? RemoteError.hostKeyChanged : RemoteError.serverNotTrusted
        case .acceptOnce:
            return certificate.publicKeyPin
        case .acceptAndSave:
            let entry = TrustedCertificateStore.Entry(
                certificateFingerprint: certificate.fingerprint, publicKeyPin: certificate.publicKeyPin
            )
            do {
                try await context.certificates.trust(entry, host: server.host, port: server.port)
            } catch {
                Self.logger.error("Saving a certificate failed: \(error.localizedDescription, privacy: .public)")
            }
            return certificate.publicKeyPin
        }
    }

    /// Connects with verification off and a throwaway user name only to read the certificate.
    /// The real password is never sent to an untrusted server.
    private func probeCertificate(_ server: FTPServer) async throws -> X509Certificate? {
        guard let connection = FTPConnection() else { return nil }
        var probe = server
        probe.user = "dualpane-certificate-probe"
        probe.password = nil
        probe.pinnedKey = nil
        do {
            let reply = try await connection.perform(probe, url: probe.url(for: .root), verifyTLS: false) { easy in
                easy.set(CURLOPT_NOBODY, 1)
                easy.set(CURLOPT_CERTINFO, 1)
            }
            return reply.certificate.flatMap(X509Certificate.init(der:))
        } catch let failure as FTPFailure {
            // The login fails (as intended); the TLS handshake already gave us the certificate.
            return failure.certificate.flatMap(X509Certificate.init(der:))
        }
    }
}

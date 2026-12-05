import Connections
import Foundation
import os
import Security

/// Login details the delegate answers challenges with. Changed only between sessions.
struct WebDAVCredentials: Sendable {
    var user: String?
    var password: String?
}

/// What the delegate saw when it refused a server certificate, for the login to ask the user.
struct RejectedCertificate: Sendable {
    let certificate: X509Certificate
    let host: String
    let port: Int
    /// A pin was saved for this server and the certificate doesn't match it.
    let pinMismatch: Bool
}

/// Answers URLSession's challenges (password, server certificate) and keeps the HTTP method on
/// redirects. One per session; URLSession keeps it alive until the session is invalidated.
final class WebDAVSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let credentials: WebDAVCredentials
    private let certificates: TrustedCertificateStore
    /// Pins the user accepted for this connection only ("trust once").
    private let acceptedPins = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    private let lastRejected = OSAllocatedUnfairLock<RejectedCertificate?>(initialState: nil)

    init(credentials: WebDAVCredentials, certificates: TrustedCertificateStore, acceptedPins: Set<String>) {
        self.credentials = credentials
        self.certificates = certificates
        self.acceptedPins.withLock { $0 = acceptedPins }
    }

    /// The certificate refused most recently, if any; reading clears it.
    func takeRejectedCertificate() -> RejectedCertificate? {
        lastRejected.withLock { value in
            defer { value = nil }
            return value
        }
    }

    func urlSession(
        _: URLSession, task _: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            return await serverTrust(challenge)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodDefault:
            // Answer once per request; a second challenge means the password was wrong, and
            // the 401 goes back to the login, which asks the user.
            guard challenge.previousFailureCount == 0, let user = credentials.user,
                  let password = credentials.password
            else { return (.rejectProtectionSpace, nil) }
            // `.forSession` keeps it in this session's in-memory store (the session is ephemeral),
            // so later requests don't each need a 401 round trip. Never the Keychain or disk.
            return (.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
        default:
            return (.performDefaultHandling, nil)
        }
    }

    private func serverTrust(
        _ challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
        // May check revocation over the network; this runs on URLSession's delegate queue, not the main actor.
        if SecTrustEvaluateWithError(trust, nil) {
            return (.performDefaultHandling, nil)
        }
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              let certificate = X509Certificate(der: SecCertificateCopyData(leaf) as Data)
        else { return (.cancelAuthenticationChallenge, nil) }
        let saved = await certificates.entry(host: space.host, port: space.port)
        let pin = certificate.publicKeyPin
        if saved?.publicKeyPin == pin || acceptedPins.withLock({ $0.contains(pin) }) {
            return (.useCredential, URLCredential(trust: trust))
        }
        lastRejected.withLock {
            $0 = RejectedCertificate(
                certificate: certificate, host: space.host, port: space.port, pinMismatch: saved != nil
            )
        }
        return (.cancelAuthenticationChallenge, nil)
    }

    /// URLSession turns e.g. a redirected PROPFIND into a GET. Keep the method, headers and body,
    /// but only on the same host: credentials and data must not go to a server the user didn't name.
    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let original = task.originalRequest, let target = request.url,
              target.host() == original.url?.host()
        else { return nil }
        var redirected = original
        redirected.url = target
        return redirected
    }
}

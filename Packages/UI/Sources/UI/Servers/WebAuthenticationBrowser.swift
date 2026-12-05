import AppKit
import AuthenticationServices
import Connections
import os

/// Shows a service's sign-in page with `ASWebAuthenticationSession` (ADR 0013).
///
/// The system browser sheet shares cookies with Safari, so a user already signed in to Google or
/// Dropbox only confirms access. The redirect to the app's scheme is caught by the session itself,
/// so the app doesn't need to register the scheme with Launch Services.
@MainActor
public final class WebAuthenticationBrowser: NSObject, OAuthBrowser, ASWebAuthenticationPresentationContextProviding {
    /// Kept alive while the sheet is open; the system holds it only weakly.
    private var current: ASWebAuthenticationSession?

    /// Creates a browser.
    override public init() {}

    public func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
        defer { current = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                if let callback {
                    once.resume(.success(callback))
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin || error == nil {
                    once.resume(.failure(OAuthError.cancelled))
                } else if let error {
                    once.resume(.failure(error))
                }
            }
            session.presentationContextProvider = self
            current = session
            if !session.start() {
                once.resume(.failure(OAuthError.cancelled))
            }
        }
    }

    public nonisolated func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // The system asks on the main thread.
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}

/// Resumes a continuation at most once: the completion handler and a failed `start()` may both report.
private final class ResumeOnce: Sendable {
    private let continuation: OSAllocatedUnfairLock<CheckedContinuation<URL, any Error>?>

    init(_ continuation: CheckedContinuation<URL, any Error>) {
        self.continuation = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(_ result: Result<URL, any Error>) {
        let pending = continuation.withLock { value in
            defer { value = nil }
            return value
        }
        pending?.resume(with: result)
    }
}

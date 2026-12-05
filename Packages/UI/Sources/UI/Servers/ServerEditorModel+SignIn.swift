import Connections

/// "Sign in with Google/Dropbox" in the editor of a cloud server.
extension ServerEditorModel {
    /// Title of the sign-in button, e.g. "Sign in with Dropbox".
    var signInTitle: String {
        switch draft.kind {
        case .googleDrive: String(localized: "Sign in with Google", bundle: .module)
        case .dropbox: String(localized: "Sign in with Dropbox", bundle: .module)
        default: String(localized: "Sign In", bundle: .module)
        }
    }

    /// Whether the sign-in button can be pressed.
    var canSignIn: Bool {
        !isUnconfiguredCloud && signInState != .signingIn && signInState != .checking
    }

    /// Opens the service's sign-in page. Closing it is not an error: the state just goes back.
    func signIn() async {
        signInState = .signingIn
        do {
            try await servers.signIn(profile)
            signInState = .signedIn
        } catch {
            signInState = Self.isCancellation(error) ? .signedOut : .failed(Self.message(for: error))
        }
    }

    /// Forgets the sign-in.
    func signOut() async {
        do {
            try await servers.signOut(profile)
            signInState = .signedOut
        } catch {
            signInState = .failed(Self.message(for: error))
        }
    }

    /// The user closed the browser sheet (or the task was cancelled): nothing to report.
    static func isCancellation(_ error: any Error) -> Bool {
        (error as? OAuthError) == .cancelled || error is CancellationError
    }
}

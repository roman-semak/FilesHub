import Connections
import SwiftUI

/// The sheet for one ``AuthPromptCenter`` question: a password, a key passphrase, whether to
/// trust a server's identity, or an archive's password.
struct AuthPromptSheet: View {
    let question: AuthPromptCenter.Question
    let center: AuthPromptCenter

    var body: some View {
        switch question.kind {
        case let .password(failedBefore):
            SecretPrompt(
                title: String(localized: "Password for “\(question.profile?.name ?? "")”", bundle: .module),
                message: question.profile?.displayAddress ?? "",
                failedBefore: failedBefore,
                failedMessage: String(localized: "The password was not accepted. Try again.", bundle: .module)
            ) { center.answer(question.id, secret: $0) }
        case let .passphrase(path, failedBefore):
            SecretPrompt(
                title: String(
                    localized: "Passphrase for the key “\((path as NSString).lastPathComponent)”",
                    bundle: .module
                ),
                message: path,
                failedBefore: failedBefore,
                failedMessage: String(localized: "The passphrase is wrong. Try again.", bundle: .module)
            ) { center.answer(question.id, secret: $0) }
        case let .trust(request):
            TrustPrompt(request: request) { center.answer(question.id, trust: $0) }
        case let .archivePassword(name, failedBefore):
            // Archive passwords stay in memory unless the user ticks "Remember in Keychain".
            SecretPrompt(
                title: String(localized: "Password for the archive “\(name)”", bundle: .module),
                message: String(localized: "The archive is encrypted. Enter its password to open it.", bundle: .module),
                failedBefore: failedBefore,
                failedMessage: String(localized: "The password is wrong. Try again.", bundle: .module),
                rememberByDefault: false,
                confirmTitle: String(localized: "Open", bundle: .module)
            ) { center.answer(question.id, secret: $0) }
        }
    }
}

private struct SecretPrompt: View {
    let title: String
    let message: String
    let failedBefore: Bool
    let failedMessage: String
    let onAnswer: (SecretAnswer?) -> Void
    @State private var secret = ""
    @State private var remember: Bool
    private let confirmTitle: String

    init(
        title: String,
        message: String,
        failedBefore: Bool,
        failedMessage: String,
        rememberByDefault: Bool = true,
        confirmTitle: String = String(localized: "Connect", bundle: .module),
        onAnswer: @escaping (SecretAnswer?) -> Void
    ) {
        self.title = title
        self.message = message
        self.failedBefore = failedBefore
        self.failedMessage = failedMessage
        self.confirmTitle = confirmTitle
        self.onAnswer = onAnswer
        // `@State` set from an initializer: `State(initialValue:)` seeds it the first time only.
        _remember = State(initialValue: rememberByDefault)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if failedBefore {
                Label(failedMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
            SecureField(String(localized: "Password", bundle: .module), text: $secret)
                .textFieldStyle(.roundedBorder)
                .onSubmit { onAnswer(SecretAnswer(secret: secret, remember: remember)) }
            Toggle(String(localized: "Remember in Keychain", bundle: .module), isOn: $remember)
            HStack {
                Spacer()
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) { onAnswer(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) {
                    onAnswer(SecretAnswer(secret: secret, remember: remember))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

private struct TrustPrompt: View {
    let request: TrustRequest
    let onAnswer: (TrustDecision) -> Void

    private var isChanged: Bool {
        if case .changed = request.reason {
            return true
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: isChanged ? "exclamationmark.octagon.fill" : "lock.shield")
                .font(.headline)
                .foregroundStyle(isChanged ? .red : .primary)
            Text(explanation).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "\(request.algorithm) fingerprint:", bundle: .module))
                    .font(.callout).foregroundStyle(.secondary)
                Text(request.fingerprint)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                if case let .changed(previous) = request.reason {
                    Text(String(localized: "Previously saved:", bundle: .module)).font(.callout)
                        .foregroundStyle(.secondary)
                    Text(previous).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                }
            }
            HStack {
                Spacer()
                // For a changed identity the safe choice is the default one.
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) { onAnswer(.reject) }
                    .keyboardShortcut(isChanged ? .defaultAction : .cancelAction)
                Button(String(localized: "Connect Once", bundle: .module)) { onAnswer(.acceptOnce) }
                Button(String(localized: "Trust and Connect", bundle: .module)) { onAnswer(.acceptAndSave) }
                    .keyboardShortcut(isChanged ? nil : .defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var title: String {
        isChanged
            ? String(localized: "The identity of “\(request.profile.name)” has changed", bundle: .module)
            : String(localized: "Trust “\(request.profile.name)”?", bundle: .module)
    }

    private var explanation: String {
        switch request.reason {
        case .unknown:
            String(
                localized: """
                This is the first connection to \(request.profile.displayAddress). \
                Check that the fingerprint matches the one your server administrator gave you.
                """,
                bundle: .module
            )
        case .changed:
            String(
                localized: """
                The server presents a different key than before. This can happen after a reinstall, \
                but it can also mean someone is intercepting the connection. \
                Don’t connect unless you know why it changed.
                """,
                bundle: .module
            )
        case let .untrusted(details):
            String(
                localized: """
                macOS doesn’t trust the server’s certificate (\(details)). \
                Connect only if you know the server uses its own certificate.
                """,
                bundle: .module
            )
        }
    }
}

/// Shows ``AuthPromptCenter`` questions as sheets on the view it's applied to.
struct AuthPromptsModifier: ViewModifier {
    let center: AuthPromptCenter?
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { isEnabled ? center?.current : nil },
            set: { _ in } // Answering through the buttons clears `current`.
        )) { question in
            if let center {
                AuthPromptSheet(question: question, center: center)
                    .interactiveDismissDisabled()
            }
        }
    }
}

extension View {
    /// Presents connection questions here when `isEnabled` (only one view per window may present).
    func authPrompts(_ center: AuthPromptCenter?, isEnabled: Bool = true) -> some View {
        modifier(AuthPromptsModifier(center: center, isEnabled: isEnabled))
    }
}

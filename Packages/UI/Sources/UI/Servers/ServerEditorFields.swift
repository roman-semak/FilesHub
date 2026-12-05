import AppKit
import Connections
import SwiftUI

/// The protocol-specific rows of the server editor, in the order ``ServerEditorModel/fields`` gives.
struct ServerEditorFields: View {
    @Bindable var model: ServerEditorModel

    var body: some View {
        ForEach(model.fields, id: \.self) { field in
            row(field)
        }
    }

    @ViewBuilder
    private func row(_ field: ServerEditorModel.Field) -> some View {
        switch field {
        case .host:
            TextField(
                String(localized: "Server", bundle: .module), text: $model.draft.host,
                prompt: Text(verbatim: model.draft.kind == .smb ? "nas.local" : "example.com")
            )
        case .port:
            TextField(
                String(localized: "Port", bundle: .module), text: $model.portText,
                prompt: Text(verbatim: String(model.draft.kind.defaultPort))
            )
        case .share:
            TextField(
                String(localized: "Share", bundle: .module), text: optional(\.share), prompt: Text(verbatim: "Public")
            )
        case .endpoint, .region, .bucket, .pathStyle:
            s3Row(field)
        case .user:
            TextField(userLabel, text: optional(\.user), prompt: Text(userPrompt))
        case .authMethod:
            authPicker
        case .password:
            SecureField(String(localized: "Password", bundle: .module), text: $model.secret, prompt: Text(secretPrompt))
        case .secretAccessKey:
            SecureField(
                String(localized: "Secret access key", bundle: .module), text: $model.secret,
                prompt: Text(secretPrompt)
            )
        case .signIn:
            CloudSignInRow(model: model)
        case .startPath:
            TextField(
                model.draft.kind == .webdav || model.draft.kind == .webdavs
                    ? String(localized: "Path", bundle: .module)
                    : String(localized: "Start folder", bundle: .module),
                text: optional(\.startPath),
                prompt: Text(String(localized: "Server default", bundle: .module))
            )
        }
    }

    @ViewBuilder
    private func s3Row(_ field: ServerEditorModel.Field) -> some View {
        switch field {
        case .endpoint:
            TextField(
                String(localized: "Endpoint", bundle: .module), text: optional(\.endpoint),
                prompt: Text(String(localized: "Amazon S3", bundle: .module))
            )
        case .region:
            TextField(
                String(localized: "Region", bundle: .module), text: optional(\.region),
                prompt: Text(verbatim: "us-east-1")
            )
        case .bucket:
            TextField(
                String(localized: "Bucket", bundle: .module), text: optional(\.bucket),
                prompt: Text(String(localized: "All buckets", bundle: .module))
            )
        default:
            Toggle(
                String(localized: "Path-style addresses (MinIO and most self-hosted servers)", bundle: .module),
                isOn: $model.draft.pathStyle
            )
        }
    }

    // MARK: Login

    @ViewBuilder
    private var authPicker: some View {
        Picker(String(localized: "Log in with", bundle: .module), selection: authKind) {
            Text(String(localized: "Password", bundle: .module)).tag(AuthMethod.Kind.password)
            Text(String(localized: "Key file", bundle: .module)).tag(AuthMethod.Kind.privateKey)
            Text(String(localized: "SSH config and default keys", bundle: .module)).tag(AuthMethod.Kind.sshConfig)
        }
        if case let .privateKey(path) = model.draft.auth {
            HStack {
                Text(path.isEmpty ? String(localized: "No key chosen", bundle: .module) : path)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(path.isEmpty ? .secondary : .primary)
                Spacer()
                Button(String(localized: "Choose…", bundle: .module)) { chooseKey() }
            }
        }
    }

    private var authKind: Binding<AuthMethod.Kind> {
        Binding {
            model.draft.auth.kind
        } set: { kind in
            switch kind {
            case .password: model.draft.auth = .password
            case .privateKey: if case .privateKey = model.draft.auth {} else {
                    model.draft.auth = .privateKey(path: "")
                }
            case .sshConfig: model.draft.auth = .sshConfig
            case .accessKey: model.draft.auth = .accessKey
            case .oauth: model.draft.auth = .oauth
            }
        }
    }

    private var userLabel: String {
        model.draft.kind == .s3
            ? String(localized: "Access key ID", bundle: .module)
            : String(localized: "User", bundle: .module)
    }

    private var userPrompt: String {
        switch model.draft.kind {
        case .sftp: String(localized: "From SSH config or your Mac user name", bundle: .module)
        case .smb: String(localized: "Guest", bundle: .module)
        case .s3: ""
        default: String(localized: "Anonymous", bundle: .module)
        }
    }

    private var secretPrompt: String {
        model.hasSavedSecret
            ? String(localized: "Saved in the Keychain", bundle: .module)
            : String(localized: "Ask when connecting", bundle: .module)
    }

    /// A text binding for an optional profile field: empty text means `nil`.
    private func optional(_ keyPath: WritableKeyPath<ConnectionProfile, String?>) -> Binding<String> {
        Binding { model.draft[keyPath: keyPath] ?? "" } set: { model.draft[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh")
        panel.message = String(localized: "Choose the private key (not the .pub file).", bundle: .module)
        if panel.runModal() == .OK, let url = panel.url {
            model.draft.auth = .privateKey(path: url.path)
        }
    }
}

/// Signed-in state of a cloud server, with "Sign in with …" or "Sign Out".
private struct CloudSignInRow: View {
    let model: ServerEditorModel

    var body: some View {
        LabeledContent(String(localized: "Account", bundle: .module)) {
            switch model.signInState {
            case .checking:
                ProgressView().controlSize(.small)
            case .signingIn:
                HStack {
                    ProgressView().controlSize(.small)
                    Text(String(localized: "Waiting for the browser…", bundle: .module))
                }
            case .signedIn:
                HStack {
                    Label(signedInText, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button(String(localized: "Sign Out", bundle: .module)) { Task { await model.signOut() } }
                }
            case .signedOut:
                signInButton
            case let .failed(message):
                VStack(alignment: .leading) {
                    Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    signInButton
                }
            }
        }
    }

    private var signInButton: some View {
        Button(model.signInTitle) { Task { await model.signIn() } }
            .disabled(!model.canSignIn)
    }

    private var signedInText: String {
        if let account = model.draft.user, !account.isEmpty {
            return String(localized: "Signed in as \(account)", bundle: .module)
        }
        return String(localized: "Signed in", bundle: .module)
    }
}

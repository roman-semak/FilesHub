import AppKit
import Connections
import SwiftUI

/// Form for a saved server. Holds a draft; nothing is saved until "Save".
struct ServerEditorView: View {
    let servers: ServersModel
    let isNew: Bool
    let onDone: () -> Void
    @State private var draft: ConnectionProfile
    @State private var portText: String
    @State private var testState: TestState = .idle
    @State private var saveError: String?

    private enum TestState: Equatable {
        case idle, running, succeeded
        case failed(String)
    }

    init(servers: ServersModel, profile: ConnectionProfile, isNew: Bool, onDone: @escaping () -> Void) {
        self.servers = servers
        self.isNew = isNew
        self.onDone = onDone
        _draft = State(initialValue: profile)
        _portText = State(initialValue: profile.port.map(String.init) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? String(localized: "New Server", bundle: .module) : String(
                localized: "Edit Server",
                bundle: .module
            ))
            .font(.headline)
            Form {
                TextField(String(localized: "Name", bundle: .module), text: $draft.name)
                Picker(String(localized: "Protocol", bundle: .module), selection: $draft.kind) {
                    Text(verbatim: "SFTP").tag(ConnectionKind.sftp)
                    Text(verbatim: "FTP").tag(ConnectionKind.ftp)
                    Text(String(localized: "FTPS (explicit TLS)", bundle: .module)).tag(ConnectionKind.ftps)
                    Text(String(localized: "FTPS (implicit TLS)", bundle: .module)).tag(ConnectionKind.ftpsImplicit)
                }
                TextField(
                    String(localized: "Server", bundle: .module),
                    text: $draft.host,
                    prompt: Text(verbatim: "example.com")
                )
                TextField(
                    String(localized: "Port", bundle: .module), text: $portText,
                    prompt: Text(verbatim: String(draft.kind.defaultPort))
                )
                TextField(String(localized: "User", bundle: .module), text: userBinding, prompt: Text(userPrompt))
                if draft.kind == .sftp {
                    authPicker
                }
                TextField(
                    String(localized: "Start folder", bundle: .module), text: startPathBinding,
                    prompt: Text(String(localized: "Server default", bundle: .module))
                )
            }
            if draft.kind == .ftp {
                Label(
                    String(localized: "Plain FTP sends your password and files unencrypted.", bundle: .module),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(.orange)
            }
            testStatus
            if let saveError {
                Text(saveError).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Button(String(localized: "Test Connection", bundle: .module)) { test() }
                    .disabled(!isValid || testState == .running)
                Spacer()
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) { onDone() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Save", bundle: .module)) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    // MARK: Fields

    @ViewBuilder
    private var authPicker: some View {
        Picker(String(localized: "Log in with", bundle: .module), selection: authKind) {
            Text(String(localized: "Password", bundle: .module)).tag(AuthKind.password)
            Text(String(localized: "Key file", bundle: .module)).tag(AuthKind.key)
            Text(String(localized: "SSH config and default keys", bundle: .module)).tag(AuthKind.sshConfig)
        }
        if case let .privateKey(path) = draft.auth {
            HStack {
                Text(path.isEmpty ? String(localized: "No key chosen", bundle: .module) : path)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(path.isEmpty ? .secondary : .primary)
                Spacer()
                Button(String(localized: "Choose…", bundle: .module)) { chooseKey() }
            }
        }
    }

    private enum AuthKind: Hashable {
        case password, key, sshConfig
    }

    private var authKind: Binding<AuthKind> {
        Binding {
            switch draft.auth {
            case .password: .password
            case .privateKey: .key
            case .sshConfig: .sshConfig
            }
        } set: { kind in
            switch kind {
            case .password: draft.auth = .password
            case .key: if case .privateKey = draft.auth {} else {
                    draft.auth = .privateKey(path: "")
                }
            case .sshConfig: draft.auth = .sshConfig
            }
        }
    }

    private var userBinding: Binding<String> {
        Binding { draft.user ?? "" } set: { draft.user = $0.isEmpty ? nil : $0 }
    }

    private var startPathBinding: Binding<String> {
        Binding { draft.startPath ?? "" } set: { draft.startPath = $0.isEmpty ? nil : $0 }
    }

    private var userPrompt: String {
        draft.kind == .sftp
            ? String(localized: "From SSH config or your Mac user name", bundle: .module)
            : String(localized: "Anonymous", bundle: .module)
    }

    @ViewBuilder
    private var testStatus: some View {
        switch testState {
        case .idle:
            EmptyView()
        case .running:
            HStack { ProgressView().controlSize(.small); Text(String(localized: "Connecting…", bundle: .module)) }
        case .succeeded:
            Label(String(localized: "Connected successfully.", bundle: .module), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case let .failed(message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    // MARK: Actions

    private var profile: ConnectionProfile {
        var profile = draft
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        profile.host = profile.host.trimmingCharacters(in: .whitespaces)
        if profile.name.isEmpty {
            profile.name = profile.host
        }
        profile.port = Int(portText)
        if profile.kind != .sftp {
            profile.auth = .password
        }
        return profile
    }

    private var isValid: Bool {
        let portOK = portText.isEmpty || Int(portText).map { (1 ... 65535).contains($0) } == true
        let keyOK = if case let .privateKey(path) = draft.auth, draft.kind == .sftp {
            !path.isEmpty
        } else {
            true
        }
        return !draft.host.trimmingCharacters(in: .whitespaces).isEmpty && portOK && keyOK
    }

    private func test() {
        testState = .running
        let profile = profile
        Task {
            do {
                try await servers.test(profile)
                testState = .succeeded
            } catch {
                let localized = error as? LocalizedError
                let message = [localized?.errorDescription ?? error.localizedDescription, localized?.failureReason]
                    .compactMap(\.self).joined(separator: " ")
                testState = .failed(message)
            }
        }
    }

    private func save() {
        let profile = profile
        Task {
            do {
                try await servers.save(profile)
                onDone()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh")
        panel.message = String(localized: "Choose the private key (not the .pub file).", bundle: .module)
        if panel.runModal() == .OK, let url = panel.url {
            draft.auth = .privateKey(path: url.path)
        }
    }
}

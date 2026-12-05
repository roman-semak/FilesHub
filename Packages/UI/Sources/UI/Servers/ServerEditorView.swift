import Connections
import SwiftUI

/// Form for a saved server. Holds a draft; nothing is saved until "Save".
/// The rules (which fields a protocol has, validation, sign-in) live in ``ServerEditorModel``.
struct ServerEditorView: View {
    let onDone: () -> Void
    @State private var model: ServerEditorModel

    init(servers: ServersModel, profile: ConnectionProfile, isNew: Bool, onDone: @escaping () -> Void) {
        self.onDone = onDone
        _model = State(initialValue: ServerEditorModel(servers: servers, profile: profile, isNew: isNew))
    }

    var body: some View {
        // `@Bindable` turns the @Observable model into `$model.x` bindings for the text fields.
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            Text(model.isNew
                ? String(localized: "New Server", bundle: .module)
                : String(localized: "Edit Server", bundle: .module))
                .font(.headline)
            Form {
                TextField(
                    String(localized: "Name", bundle: .module), text: $model.draft.name,
                    prompt: Text(model.draft.kind.serviceName)
                )
                Picker(String(localized: "Protocol", bundle: .module), selection: kindBinding) {
                    ForEach(model.kinds, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                ServerEditorFields(model: model)
            }
            notes
            if !model.problems.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.problems, id: \.self) { Text($0) }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            testStatus
            if let saveError = model.saveError {
                Text(saveError).foregroundStyle(.red).font(.callout)
            }
            buttons
        }
        .padding(20)
        .frame(width: 480)
        // Re-read the Keychain whenever the protocol changes (secret kind, cloud sign-in).
        .task(id: model.draft.kind) { await model.refreshSavedState() }
    }

    private var kindBinding: Binding<ConnectionKind> {
        Binding { model.draft.kind } set: { model.setKind($0) }
    }

    @ViewBuilder
    private var notes: some View {
        switch model.draft.kind {
        case .ftp:
            warning(String(localized: "Plain FTP sends your password and files unencrypted.", bundle: .module))
        case .webdav:
            warning(String(localized: "Plain HTTP sends your files unencrypted.", bundle: .module))
        case .googleDrive, .dropbox:
            if model.isUnconfiguredCloud {
                let service = model.draft.kind.serviceName
                warning(
                    String(localized: "This version of DualPane isn’t set up for \(service).", bundle: .module)
                        + " " + String(localized: "You can still edit or delete this server.", bundle: .module)
                )
            }
        default:
            EmptyView()
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.orange)
    }

    @ViewBuilder
    private var testStatus: some View {
        switch model.testState {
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

    private var buttons: some View {
        HStack {
            Button(String(localized: "Test Connection", bundle: .module)) {
                Task { await model.test() }
            }
            .disabled(!model.canTest)
            Spacer()
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {
                Task {
                    await model.cancel()
                    onDone()
                }
            }
            .keyboardShortcut(.cancelAction)
            Button(String(localized: "Save", bundle: .module)) {
                Task {
                    if await model.save() {
                        onDone()
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canSave)
        }
    }
}

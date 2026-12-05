import Features
import SwiftUI

/// Toolbar button that lists the remote files being edited. Hidden while there are none.
struct RemoteEditsToolbarButton: View {
    let model: RemoteEditsModel
    @State private var isShowingList = false

    var body: some View {
        Button {
            isShowingList.toggle()
        } label: {
            Image(systemName: hasProblem ? "exclamationmark.icloud" : "icloud.and.arrow.up")
        }
        .help(String(localized: "Remote Files Being Edited", bundle: .module))
        .accessibilityLabel(String(localized: "Remote Files Being Edited", bundle: .module))
        .popover(isPresented: $isShowingList, arrowEdge: .bottom) {
            RemoteEditsListView(model: model)
        }
    }

    private var hasProblem: Bool {
        model.sessions.contains {
            switch $0.state {
            case .conflict, .failed: true
            case .synced, .uploading: false
            }
        }
    }
}

/// Every remote file being edited, with its upload state and a Stop button.
struct RemoteEditsListView: View {
    let model: RemoteEditsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.sessions.isEmpty {
                Text(String(localized: "No remote files are being edited", bundle: .module))
                    .foregroundStyle(.secondary)
                    .padding()
            }
            ForEach(model.sessions) { session in
                row(session)
                if session.id != model.sessions.last?.id {
                    Divider()
                }
            }
        }
        .frame(width: 360)
    }

    private func row(_ session: RemoteEditSession) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name).fontWeight(.medium)
                Text(session.remotePath.parent?.string ?? "/")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(stateText(session.state))
                    .font(.caption)
                    .foregroundStyle(isProblem(session.state) ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Spacer()
            actions(session)
        }
        .padding(10)
        .accessibilityElement(children: .combine)
    }

    private func actions(_ session: RemoteEditSession) -> some View {
        HStack(spacing: 6) {
            switch session.state {
            case .conflict:
                Button(String(localized: "Resolve…", bundle: .module)) { model.showConflict(session) }
            case .failed:
                Button(String(localized: "Try Again", bundle: .module)) { model.retry(session) }
            case .synced, .uploading:
                Button(String(localized: "Open", bundle: .module)) { model.reopen(session) }
            }
            Button(String(localized: "Stop", bundle: .module)) { Task { await model.stop(session) } }
                .help(String(localized: "Stop uploading changes and delete the local copy", bundle: .module))
        }
        .controlSize(.small)
    }

    private func stateText(_ state: RemoteEditSession.State) -> String {
        switch state {
        case .synced(lastUpload: nil):
            String(localized: "Saves are uploaded automatically", bundle: .module)
        case let .synced(lastUpload: .some(date)):
            String(localized: "Uploaded at \(date.formatted(date: .omitted, time: .shortened))", bundle: .module)
        case .uploading:
            String(localized: "Uploading…", bundle: .module)
        case .conflict:
            String(localized: "Changed on the server — not uploaded", bundle: .module)
        case let .failed(message):
            String(localized: "Upload failed: \(message)", bundle: .module)
        }
    }

    private func isProblem(_ state: RemoteEditSession.State) -> Bool {
        switch state {
        case .conflict, .failed: true
        case .synced, .uploading: false
        }
    }
}

extension View {
    /// The remote-edit questions: conflicts, stopping with unuploaded changes, open failures.
    /// Only one window should show them (`isEnabled`), or every window would ask.
    func remoteEditAlerts(_ model: RemoteEditsModel?, isEnabled: Bool) -> some View {
        modifier(RemoteEditAlerts(model: model, isEnabled: isEnabled))
    }
}

private struct RemoteEditAlerts: ViewModifier {
    let model: RemoteEditsModel?
    let isEnabled: Bool

    func body(content: Content) -> some View {
        openErrorAlert(stopAlert(conflictAlert(content)))
    }

    private func conflictAlert(_ content: some View) -> some View {
        let conflict = isEnabled ? model?.pendingConflict : nil
        return content.alert(
            String(localized: "“\(conflict?.name ?? "")” changed on the server", bundle: .module),
            // Each button settles or postpones the conflict, which hides the alert.
            isPresented: Binding(get: { conflict != nil }, set: { _ in }),
            presenting: conflict
        ) { session in
            Button(String(localized: "Upload Mine", bundle: .module), role: .destructive) {
                model?.resolve(session, .overwriteServer)
            }
            Button(String(localized: "Use Server Version", bundle: .module)) {
                model?.resolve(session, .useServerVersion)
            }
            Button(String(localized: "Not Now", bundle: .module), role: .cancel) { model?.postpone(session) }
        } message: { _ in
            Text(String(
                localized: """
                Someone changed it after you opened it. Uploading your version replaces their changes; \
                using the server version replaces yours.
                """,
                bundle: .module
            ))
        }
    }

    private func stopAlert(_ content: some View) -> some View {
        let stop = isEnabled ? model?.stopNeedingConfirmation : nil
        return content.alert(
            String(localized: "Discard changes to “\(stop?.name ?? "")”?", bundle: .module),
            isPresented: Binding(get: { stop != nil }, set: {
                if !$0 {
                    model?.stopNeedingConfirmation = nil
                }
            }),
            presenting: stop
        ) { session in
            Button(String(localized: "Discard Changes", bundle: .module), role: .destructive) {
                model?.stopDiscardingChanges(session)
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {
                model?.stopNeedingConfirmation = nil
            }
        } message: { _ in
            Text(String(localized: "The latest changes haven’t been uploaded to the server.", bundle: .module))
        }
    }

    private func openErrorAlert(_ content: some View) -> some View {
        let failure = isEnabled ? model?.openError : nil
        return content.alert(
            String(localized: "Can’t open “\(failure?.fileName ?? "")”", bundle: .module),
            isPresented: Binding(get: { failure != nil }, set: {
                if !$0 {
                    model?.openError = nil
                }
            }),
            presenting: failure
        ) { _ in
            Button(String(localized: "OK", bundle: .module)) { model?.openError = nil }
        } message: { failure in
            Text(failure.message)
        }
    }
}

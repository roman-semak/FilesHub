import Connections
import SwiftUI

/// What the servers sheet shows.
public enum ServerSheet: Identifiable, Equatable {
    /// The saved servers, to pick one (Connect to Server, ⇧⌘K).
    case list
    /// The editor for a server.
    case edit(ConnectionProfile, isNew: Bool)

    public var id: String {
        switch self {
        case .list: "list"
        case let .edit(profile, _): profile.id.uuidString
        }
    }
}

/// "Connect to Server": saved servers with New/Edit/Delete, and the editor in the same sheet.
struct ServersSheet: View {
    let window: DualPaneViewModel
    let servers: ServersModel
    @State var mode: ServerSheet
    /// Whether the editor returns to the list when done (it doesn't when opened from the sidebar).
    let startedInList: Bool
    @State private var selection: ConnectionProfile.ID?
    @State private var confirmingDelete: ConnectionProfile?

    var body: some View {
        Group {
            switch mode {
            case .list:
                list
            case let .edit(profile, isNew):
                ServerEditorView(servers: servers, profile: profile, isNew: isNew) {
                    if startedInList {
                        mode = .list
                    } else {
                        window.serverSheet = nil
                    }
                }
            }
        }
        // Prompts raised by "Test Connection" appear over this sheet.
        .authPrompts(window.authPrompts)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Connect to Server", bundle: .module)).font(.headline)
            List(servers.profiles, selection: $selection) { profile in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                        Text(profile.displayAddress).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: profile.kind.systemImage)
                        .accessibilityLabel(profile.kind.displayName)
                }
                .tag(profile.id)
                .contextMenu { rowMenu(profile) }
            }
            .frame(minHeight: 200)
            .overlay {
                if servers.profiles.isEmpty {
                    Text(String(localized: "No saved servers", bundle: .module)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(String(localized: "New…", bundle: .module)) {
                    mode = .edit(ConnectionProfile(name: "", kind: .sftp, host: ""), isNew: true)
                }
                Button(String(localized: "Edit…", bundle: .module)) {
                    if let selected {
                        mode = .edit(selected, isNew: false)
                    }
                }
                .disabled(selected == nil)
                Button(String(localized: "Delete…", bundle: .module)) { confirmingDelete = selected }
                    .disabled(selected == nil)
                Spacer()
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) { window.serverSheet = nil }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Connect", bundle: .module)) { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { selection = selection ?? servers.profiles.first?.id }
        .confirmationDialog(
            String(localized: "Delete “\(confirmingDelete?.name ?? "")”?", bundle: .module),
            isPresented: Binding(get: { confirmingDelete != nil }, set: {
                if !$0 {
                    confirmingDelete = nil
                }
            })
        ) {
            Button(String(localized: "Delete", bundle: .module), role: .destructive) {
                if let profile = confirmingDelete {
                    Task { try? await servers.delete(profile) }
                }
            }
        } message: {
            Text(String(localized: "The saved password is removed from the Keychain too.", bundle: .module))
        }
    }

    @ViewBuilder
    private func rowMenu(_ profile: ConnectionProfile) -> some View {
        Button(String(localized: "Connect", bundle: .module)) {
            selection = profile.id
            connect()
        }
        Button(String(localized: "Edit…", bundle: .module)) { mode = .edit(profile, isNew: false) }
        Button(String(localized: "Delete…", bundle: .module)) { confirmingDelete = profile }
    }

    private var selected: ConnectionProfile? {
        servers.profiles.first { $0.id == selection }
    }

    private func connect() {
        guard let profile = selected else { return }
        window.serverSheet = nil
        Task { await window.connect(to: profile) }
    }
}

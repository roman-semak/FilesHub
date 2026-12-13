import Plugins
import SwiftUI

/// The provider parts of a plugin's row in Settings ▸ Plugins (ADR 0019): the hosts it may reach,
/// its file systems and its secrets.
struct PluginProviderDetails: View {
    let plugin: PluginBundle
    let manager: PluginManager

    private var manifest: PluginManifest {
        plugin.manifest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !manifest.providers.isEmpty {
                Text(String(
                    localized: "File systems: \(manifest.providers.map(\.title).formatted(.list(type: .and)))",
                    bundle: .module
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !manifest.hosts.isEmpty {
                Text(String(localized: "Hosts: \(Self.hostList(manifest.hosts.sorted()))", bundle: .module))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if manager.canStoreSecrets {
                ForEach(manifest.secrets) { secret in
                    PluginSecretField(pluginID: plugin.id, secret: secret, manager: manager)
                }
            }
        }
    }

    /// `a.example.com, b.example.com:8443`.
    static func hostList(_ hosts: [PluginHost]) -> String {
        hosts.map(\.description).joined(separator: ", ")
    }
}

/// One secret: a secure field that saves to the Keychain, and whether a value is saved. The saved
/// value is never read back into the field.
struct PluginSecretField: View {
    let pluginID: String
    let secret: PluginManifest.Secret
    let manager: PluginManager
    @State private var value = ""
    @State private var isSet = false
    @State private var error: String?

    var body: some View {
        HStack {
            SecureField(secret.title, text: $value)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
                .accessibilityLabel(secret.title)
            Button(String(localized: "Save", bundle: .module)) {
                Task { await save(value) }
            }
            .disabled(value.isEmpty)
            if isSet {
                Button(String(localized: "Remove", bundle: .module)) {
                    Task { await save("") }
                }
            }
            statusLabel
        }
        .font(.caption)
        .task { isSet = await manager.isSecretSet(secret.id, of: pluginID) }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if let error {
            Text(error).foregroundStyle(.orange)
        } else if isSet {
            Label(String(localized: "Saved in the Keychain", bundle: .module), systemImage: "key.fill")
                .foregroundStyle(.secondary)
        } else {
            Text(String(localized: "Not set", bundle: .module)).foregroundStyle(.secondary)
        }
    }

    private func save(_ text: String) async {
        do {
            try await manager.setSecret(text, for: secret.id, of: pluginID)
            value = ""
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        isSet = await manager.isSecretSet(secret.id, of: pluginID)
    }
}

/// Hosts the user is asked to approve before a plugin is turned on.
struct PluginHostApproval: Identifiable {
    let pluginID: String
    let pluginName: String
    let hosts: [PluginHost]

    var id: String {
        pluginID
    }
}

extension View {
    /// Asks the user to approve `approval`'s hosts; on approval, turns the plugin on.
    func pluginHostApproval(_ approval: Binding<PluginHostApproval?>, manager: PluginManager) -> some View {
        alert(
            String(localized: "Allow network access?", bundle: .module),
            isPresented: Binding(
                get: { approval.wrappedValue != nil },
                set: { shown in
                    if !shown {
                        approval.wrappedValue = nil
                    }
                }
            ),
            presenting: approval.wrappedValue
        ) { request in
            Button(String(localized: "Allow and Turn On", bundle: .module)) {
                Task { await manager.setEnabled(true, for: request.pluginID, approvedHosts: request.hosts) }
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {}
        } message: { request in
            Text(String(
                localized: """
                “\(request.pluginName)” will be able to send HTTPS requests to these hosts, including your files \
                and the secrets you enter for it: \(PluginProviderDetails.hostList(request.hosts))
                """,
                bundle: .module
            ))
        }
    }
}

import AppKit
import Plugins
import SwiftUI

/// Settings ▸ Plugins: the installed plugins with an Enabled switch each, their commands,
/// permissions and errors, the folders that were skipped, and Reveal / Reload.
public struct PluginsSettingsView: View {
    private let manager: PluginManager
    @State private var revealError: String?

    /// Creates the view on `manager`.
    public init(manager: PluginManager) {
        self.manager = manager
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(
                    localized: "Plugins are JavaScript you install yourself. They run only when enabled.",
                    bundle: .module
                ))
                Text(String(
                    localized: "No file access; network only to the hosts a plugin lists and you approve.",
                    bundle: .module
                ))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            List {
                if manager.plugins.isEmpty {
                    Text(String(
                        localized: "No plugins installed. Add a plugin folder to the Plugins folder, then Reload.",
                        bundle: .module
                    ))
                    .foregroundStyle(.secondary)
                }
                ForEach(manager.plugins) { plugin in
                    PluginSettingsRow(plugin: plugin, manager: manager)
                }
                if !manager.issues.isEmpty {
                    Section(String(localized: "Skipped", bundle: .module)) {
                        ForEach(manager.issues) { issue in
                            Label(
                                issue.folder + ": " + issue.error.localizedDescription,
                                systemImage: "exclamationmark.triangle"
                            )
                            .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            footer
        }
        .padding()
        .frame(minWidth: 560, minHeight: 420)
    }

    private var footer: some View {
        HStack {
            Button(String(localized: "Reveal Plugins Folder", bundle: .module)) {
                Task { await reveal() }
            }
            if let revealError {
                Text(revealError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Spacer()
            Button(String(localized: "Reload", bundle: .module)) {
                Task { await manager.reload() }
            }
            .help(String(localized: "Read the Plugins folder again and restart enabled plugins", bundle: .module))
        }
    }

    private func reveal() async {
        do {
            try await PluginDirectory(url: manager.folderURL).create()
            revealError = nil
            NSWorkspace.shared.activateFileViewerSelecting([manager.folderURL])
        } catch {
            revealError = error.localizedDescription
        }
    }
}

/// One plugin: Enabled switch, name, version, description, commands, permissions and its error.
struct PluginSettingsRow: View {
    let plugin: PluginBundle
    let manager: PluginManager
    @State private var approval: PluginHostApproval?

    private var manifest: PluginManifest {
        plugin.manifest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { manager.isEnabled(plugin.id) },
                set: { enabled in setEnabled(enabled) }
            )) {
                HStack(alignment: .firstTextBaseline) {
                    Text(manifest.name).font(.headline)
                    Text(manifest.version).foregroundStyle(.secondary)
                    Text(plugin.id).font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel(String(localized: "Enable \(manifest.name)", bundle: .module))
            if let summary = manifest.summary, !summary.isEmpty {
                Text(summary).font(.callout)
            }
            if !manifest.commands.isEmpty {
                Text(String(
                    localized: "Commands: \(manifest.commands.map(\.title).formatted(.list(type: .and)))",
                    bundle: .module
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            PluginProviderDetails(plugin: plugin, manager: manager)
            ForEach(manifest.permissions.sorted { $0.rawValue < $1.rawValue }, id: \.self) { permission in
                Label(permission.title, systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = manager.errors[plugin.id] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            if manager.isEnabled(plugin.id), manager.hostsNeedingApproval(for: plugin.id) != nil {
                Button(String(localized: "Review Network Access…", bundle: .module)) { setEnabled(true) }
                    .font(.caption)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .pluginHostApproval($approval, manager: manager)
    }

    /// Turning on a plugin that reaches the network first shows its hosts for approval (ADR 0019).
    private func setEnabled(_ enabled: Bool) {
        if enabled, let hosts = manager.hostsNeedingApproval(for: plugin.id) {
            approval = PluginHostApproval(pluginID: plugin.id, pluginName: manifest.name, hosts: hosts)
            return
        }
        Task { await manager.setEnabled(enabled, for: plugin.id) }
    }
}

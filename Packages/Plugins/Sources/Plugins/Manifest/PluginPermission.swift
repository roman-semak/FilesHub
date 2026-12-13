import Foundation

/// What a plugin asks for in its manifest beyond the basics. Reading the panes' paths and
/// selection and showing a message are always allowed.
public enum PluginPermission: String, Sendable, Hashable, CaseIterable, Codable {
    /// Ask the operation engine to copy, move, trash, rename and create folders.
    case operations
    /// Send HTTPS requests with `dualpane.fetch`, only to the hosts the manifest lists (ADR 0019).
    case network

    /// What the permission allows, for Settings ▸ Plugins.
    public var title: String {
        switch self {
        case .operations:
            String(localized: "Copy, move, rename, create folders and move to the Trash", bundle: .module)
        case .network:
            String(localized: "Connect over HTTPS to the hosts listed below", bundle: .module)
        }
    }
}

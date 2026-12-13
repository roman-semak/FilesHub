public extension PluginManifest {
    /// A secret the plugin needs (an API token, a password), entered by the user in
    /// Settings ▸ Plugins and kept in the Keychain (ADR 0019).
    ///
    /// The script never sees the value: it writes `{{secret:<id>}}` in a request header or text body,
    /// and DualPane fills it in, only for requests to ``hosts``.
    struct Secret: Sendable, Equatable, Identifiable {
        /// Id inside the plugin (letters, digits, `-`, `_`).
        public let id: String
        /// Label shown next to the field in Settings.
        public let title: String
        /// The only hosts this secret may be sent to; all of them are in the manifest's `hosts`.
        public let hosts: Set<PluginHost>
    }

    /// A file system the plugin provides. It appears in the sidebar as a location the user can
    /// open in a pane; the script implements it with `dualpane.registerProvider(id, …)`.
    struct Provider: Sendable, Equatable, Identifiable {
        /// Id inside the plugin (letters, digits, `-`, `_`).
        public let id: String
        /// Name shown in the sidebar.
        public let title: String
    }
}

extension PluginManifestFile {
    struct Secret: Decodable {
        var id: String?
        var title: String?
        var hosts: [String]?
    }

    struct Provider: Decodable {
        var id: String?
        var title: String?
    }
}

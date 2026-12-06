/// A plugin command's full id, `plugin.<pluginId>.<commandId>`: the id the palette's recents and
/// `keymap.json` use. Neither part may contain a dot (see the manifest rules), so it splits back.
public struct PluginCommandID: Hashable, Sendable, CustomStringConvertible {
    /// The prefix every plugin command id starts with.
    public static let prefix = "plugin."

    /// The plugin's id.
    public let pluginID: String
    /// The command's id inside the plugin.
    public let commandID: String

    /// Creates an id from its parts.
    public init(pluginID: String, commandID: String) {
        self.pluginID = pluginID
        self.commandID = commandID
    }

    /// Parses `plugin.<pluginId>.<commandId>`.
    public init?(_ fullID: String) {
        guard fullID.hasPrefix(Self.prefix) else { return nil }
        let parts = fullID.dropFirst(Self.prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        pluginID = String(parts[0])
        commandID = String(parts[1])
    }

    /// `plugin.<pluginId>.<commandId>`.
    public var fullID: String {
        "\(Self.prefix)\(pluginID).\(commandID)"
    }

    public var description: String {
        fullID
    }
}

/// One entry of the ⌘K palette: a command as it looks right now, and how to run it.
public struct CommandDescriptor: Identifiable {
    /// Stable id, saved in the recents list (e.g. `pane.newFolder`, `window.compareFolders`).
    public let id: String
    /// Title, the same as the menu item.
    public let title: String
    /// Group, shown as a subtitle.
    public let subtitle: String?
    /// SF Symbol name.
    public let symbol: String
    /// The shortcut shown on the right.
    public let shortcut: CommandShortcut?
    /// Whether the command can run now. Disabled commands are shown dimmed and can't be run.
    public let isEnabled: Bool
    /// Runs the command.
    public let action: @MainActor () -> Void

    /// Creates a descriptor.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbol: String,
        shortcut: CommandShortcut? = nil,
        isEnabled: Bool = true,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.action = action
    }
}

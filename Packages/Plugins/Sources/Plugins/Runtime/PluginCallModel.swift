/// What a command sees when it runs: a read-only snapshot of the window, taken when the command
/// was invoked. Exposed to JavaScript as `dualpane.context` and as the handler's argument.
public struct PluginContext: Sendable, Equatable {
    /// The active pane's folder (absolute path).
    public var activePath: String
    /// The other pane's folder (absolute path).
    public var otherPath: String
    /// The items the command acts on in the active pane: the selection, or the item under the
    /// cursor when nothing is selected (absolute paths).
    public var selection: [String]

    /// Creates a context.
    public init(activePath: String, otherPath: String, selection: [String]) {
        self.activePath = activePath
        self.otherPath = otherPath
        self.selection = selection
    }
}

/// A file operation a plugin asked for. It is only a description: the host turns it into an
/// `OperationRequest` and submits it to the operation engine (conflicts, Trash, undo all apply).
/// Relative paths are resolved against the active pane (items) or the other pane (destinations).
public enum PluginAction: Sendable, Equatable {
    /// Copy items from the active pane into a folder of the other pane (its own folder when `nil`).
    case copy(items: [String], folder: String?)
    /// Move items from the active pane into a folder of the other pane (its own folder when `nil`).
    case move(items: [String], folder: String?)
    /// Move items of the active pane to the Trash. There is no permanent delete.
    case trash(items: [String])
    /// Create a folder in the active pane's file system.
    case makeDirectory(path: String)
    /// Rename an item of the active pane in place.
    case rename(path: String, newName: String)
}

/// What one command call produced.
public struct PluginCallResult: Sendable, Equatable {
    /// The operations to submit, in the order the plugin asked for them.
    public var actions: [PluginAction]
    /// Messages to show the user.
    public var messages: [String]

    /// Creates a result.
    public init(actions: [PluginAction] = [], messages: [String] = []) {
        self.actions = actions
        self.messages = messages
    }
}

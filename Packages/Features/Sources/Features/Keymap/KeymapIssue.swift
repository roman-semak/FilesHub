import Foundation

/// A problem found in `keymap.json`. The entry is skipped; everything else still applies.
public enum KeymapIssue: Sendable, Equatable, LocalizedError {
    /// The file isn't valid JSON (or not the expected shape); the reason is attached.
    case unreadableFile(String)
    /// No command has this id.
    case unknownCommand(String)
    /// The text isn't a shortcut, e.g. `"cmd+banana"`.
    case invalidShortcut(String, command: String)
    /// The shortcut belongs to macOS or the app (e.g. ⌘Q).
    case reservedShortcut(KeyShortcut, command: String, reservedFor: String)

    public var errorDescription: String? {
        switch self {
        case let .unreadableFile(reason):
            String(localized: "keymap.json can’t be read: \(reason)", bundle: .module)
        case let .unknownCommand(id):
            String(localized: "Unknown command “\(id)” in keymap.json", bundle: .module)
        case let .invalidShortcut(text, command):
            String(localized: "“\(text)” for “\(command)” isn’t a valid shortcut", bundle: .module)
        case let .reservedShortcut(shortcut, command, name):
            String(
                localized: "\(shortcut.displayString) for “\(command)” is reserved for \(name)", bundle: .module
            )
        }
    }
}

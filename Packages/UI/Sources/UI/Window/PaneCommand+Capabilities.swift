import VFS

extension PaneCommand {
    /// Whether the file systems involved can do this command at all. Menus disable it otherwise,
    /// and the keyboard just beeps.
    /// - Parameters:
    ///   - active: capabilities of the file system the pane's *items* are on (what rename, Trash and
    ///     F6 act on).
    ///   - other: capabilities of the other pane's folder (the destination of F5/F6).
    ///   - sameProvider: both panes show the same file system, so F6 is a `move` there.
    ///   - folder: capabilities of the pane's own folder, which creating things (new folder, paste,
    ///     batch rename) needs. It differs from `active` only in a search-results pane, whose
    ///     folder is read-only while its items are real files. `nil` means the same as `active`.
    func isSupported(
        active: ProviderCapabilities,
        other: ProviderCapabilities,
        sameProvider: Bool,
        folder: ProviderCapabilities? = nil
    ) -> Bool {
        let folder = folder ?? active
        return switch self {
        case .rename: active.contains(.move)
        case .batchRename: folder.contains(.move)
        case .newFolder: folder.contains(.makeDirectory)
        case .newFile, .paste, .moveHere: folder.contains(.write)
        case .trash, .deletePermanently: active.contains(.delete)
        case .copyToOtherPane: other.contains(.write)
        // The archive goes to the other pane, or next to the items when the other pane is read-only.
        case .createArchive: other.contains(.write) || folder.contains(.write)
        case .moveToOtherPane:
            // Across file systems a move is a copy and then a delete of the source.
            if sameProvider {
                active.contains(.move)
            } else {
                other.contains(.write) && active.contains(.delete)
            }
        default: true
        }
    }
}

/// Moves that are a copy followed by a delete, not an atomic rename (S3, see ``ProviderCapabilities/moveIsCopy``).
enum MoveSafety {
    /// Whether moving from `source` to `destination` involves a file system whose move is copy + delete,
    /// so the user is told before it starts.
    static func isCopyThenDelete(from source: any FileSystemProvider, to destination: any FileSystemProvider) -> Bool {
        source.capabilities.contains(.moveIsCopy) || destination.capabilities.contains(.moveIsCopy)
    }
}

public extension DualPaneViewModel {
    /// Whether `command` from the pane at `side` is possible on the file systems shown.
    func canPerform(_ command: PaneCommand, from side: Side) -> Bool {
        if command == .openInTerminal {
            return showsLocalDisk(side)
        }
        if command == .pinFolder || command == .pinCurrentFolder {
            return pinAction(command, from: side) != nil
        }
        if command.isViewCommand {
            return pane(side).canPerformView(command)
        }
        let source = pane(side)
        let active = source.operationProvider
        let other = pane(side.other).provider
        return command.isSupported(
            active: active.capabilities, other: other.capabilities, sameProvider: active.id == other.id,
            folder: source.provider.capabilities
        )
    }
}

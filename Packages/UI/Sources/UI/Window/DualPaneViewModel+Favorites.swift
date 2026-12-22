import AppKit
import Core

/// Pinning folders to the sidebar's Favorites.
extension DualPaneViewModel {
    /// The folders `command` would pin or unpin from the pane at `side`: the selected folders (the cursor
    /// folder if nothing is selected) for ``PaneCommand/pinFolder``, the shown folder for
    /// ``PaneCommand/pinCurrentFolder``. Empty for a server, an archive or a search, whose paths aren't
    /// places on this Mac.
    func pinTargets(_ command: PaneCommand, from side: Side) -> [VFSPath] {
        guard showsLocalDisk(side), !pane(side).isResultsList else { return [] }
        if command == .pinCurrentFolder {
            return [pane(side).path]
        }
        return pane(side).operationTargets.filter { $0.kind == .directory }.map(\.path)
    }

    /// What a pin command does now: pin the folders that aren't favorites yet, or, when they are all pinned
    /// already, remove them. `nil` when there is nothing to do (no folder, or only standard places like Downloads).
    enum PinAction: Equatable {
        case add([VFSPath])
        case remove([VFSPath])
    }

    func pinAction(_ command: PaneCommand, from side: Side) -> PinAction? {
        let targets = pinTargets(command, from: side)
        guard !targets.isEmpty else { return nil }
        if targets.allSatisfy(sidebar.isPinned) {
            return .remove(targets)
        }
        let new = targets.filter { !sidebar.isFavorite($0) }
        return new.isEmpty ? nil : .add(new)
    }

    /// Runs the two pin commands. Returns `false` for any other command.
    func performFavoriteCommand(_ command: PaneCommand, from side: Side) -> Bool {
        guard command == .pinFolder || command == .pinCurrentFolder else { return false }
        switch pinAction(command, from: side) {
        case let .add(paths): sidebar.pin(paths)
        case let .remove(paths): paths.forEach(sidebar.unpin)
        case nil: NSSound.beep()
        }
        return true
    }
}

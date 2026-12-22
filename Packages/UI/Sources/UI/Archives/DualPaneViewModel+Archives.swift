import AppKit
import Core
import Operations
import VFS

/// Archives as folders (Return, ⌃PageDown) and Create Archive (⌥F5).
extension DualPaneViewModel {
    /// Lets `pane` open archive files as folders on Return / double-click.
    func wireArchives(_ pane: PaneViewModel) {
        pane.onOpenArchive = { [weak self] pane, item in
            guard let self, let archives, archives.canOpen(name: item.name) else { return false }
            openArchive(item, in: pane)
            return true
        }
    }

    /// Runs ⌃PageDown (open as archive) or ⌥F5 (create archive) from the pane at `side`.
    func performArchiveCommand(_ command: PaneCommand, from side: Side) {
        if command == .openArchive {
            openCursorAsArchive(from: side)
        } else {
            showCreateArchive(from: side)
        }
    }

    /// ⌃PageDown: tries the file under the cursor as an archive, whatever its name.
    func openCursorAsArchive(from side: Side) {
        let pane = pane(side)
        guard archives != nil, let item = pane.cursorItem, item.kind != .directory else {
            NSSound.beep()
            return
        }
        openArchive(item, in: pane)
    }

    /// Opens `item` (a file shown in `outer`) as a folder in the same tab. Going up from the
    /// archive's root brings `outer`'s folder back, with the cursor on the archive.
    func openArchive(_ item: FileItem, in outer: PaneViewModel) {
        guard let archives else { return }
        Task {
            do {
                let provider = try await archives.open(item, in: outer.operationProvider)
                let pane = makeArchivePane(provider, named: item, outer: outer)
                for side in [Side.left, .right] where tabs(side).contains(outer) {
                    tabs(side).replace(outer, with: pane)
                }
            } catch is CancellationError {
                return
            } catch {
                archiveError = ConnectionFailure(
                    serverName: item.name,
                    message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                    detail: nil
                )
            }
        }
    }

    private func makeArchivePane(
        _ provider: any FileSystemProvider,
        named item: FileItem,
        outer: PaneViewModel
    ) -> PaneViewModel {
        let pane = PaneViewModel(
            provider: provider, path: .root, sortOrder: outer.sortOrder, showsHidden: outer.showsHidden
        )
        pane.adoptView(of: outer)
        pane.locationName = item.name
        // Files inside open as a temporary local copy, like files on a server. The archive is
        // read-only, so edits to them can't be saved back.
        pane.onOpenFile = { [weak self] file in self?.editRemote(file, on: provider) }
        // `outer` stays alive (stopped) in this closure until the archive tab goes away.
        pane.onExitRoot = { [weak self] archivePane in
            self?.leaveArchive(archivePane, to: outer, selecting: item.path)
        }
        wireArchives(pane)
        return pane
    }

    private func leaveArchive(_ archivePane: PaneViewModel, to outer: PaneViewModel, selecting archive: VFSPath) {
        // A fresh pane on the old folder: a stopped pane can't be started again.
        let back = outer.makeSibling(at: outer.path)
        for side in [Side.left, .right] where tabs(side).contains(archivePane) {
            tabs(side).replace(archivePane, with: back, selecting: archive)
        }
    }

    /// Clears the "can't open archive" alert.
    public func dismissArchiveError() {
        archiveError = nil
    }

    // MARK: Create Archive

    /// ⌥F5: asks for the archive's name and format. It goes to the other pane's folder (like
    /// Total Commander), or next to the items when the other pane can't be written to.
    func showCreateArchive(from side: Side) {
        let pane = pane(side)
        let items = pane.operationTargets
        guard archives != nil, !items.isEmpty, canPerform(.createArchive, from: side) else {
            NSSound.beep()
            return
        }
        let other = self.pane(side.other)
        let otherFolder = other.provider.capabilities.contains(.write) ? Location(other.provider, other.path) : nil
        prompt = .archive(ArchiveDraft(
            source: pane.operationProvider,
            items: items,
            folder: pane.path,
            otherFolder: otherFolder,
            allowsSameFolder: !pane.isResultsList
        ))
    }

    /// Queues the archive the user confirmed. Returns `false` (and shows why) for an invalid name.
    @discardableResult
    public func confirmArchive(_ draft: ArchiveDraft) async -> Bool {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        guard let archives, let destination = draft.destination, !name.isEmpty, !name.contains("/"),
              name != ".", name != "..", let target = try? destination.path.appending(draft.fileName)
        else {
            var draft = draft
            draft.error = OperationError.invalidName(draft.name).localizedDescription
            prompt = .archive(draft)
            return false
        }
        prompt = nil
        let job = ArchiveCreation(
            from: draft.source, items: draft.items.map(\.path), to: destination.provider, target: target,
            format: draft.format, service: archives
        )
        await history.run(.createArchive(job))
        for pane in [left, right] where pane.provider.id == destination.provider.id && pane.path == destination.path {
            pane.reveal(target)
        }
        return true
    }
}

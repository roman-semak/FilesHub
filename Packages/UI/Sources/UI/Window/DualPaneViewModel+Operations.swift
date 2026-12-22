import AppKit
import Core
import Operations
import VFS

/// File commands of the window: they need both panes, the clipboard or a dialog.
extension DualPaneViewModel {
    /// Runs a file command from the pane at `side`. Returns `false` if it isn't a file command.
    func performFileCommand(_ command: PaneCommand, from side: Side) -> Bool {
        guard canPerform(command, from: side) else {
            // The menu item is disabled too; the keyboard gets the usual "can't do that" sound.
            NSSound.beep()
            return true
        }
        if command == .openArchive || command == .createArchive {
            performArchiveCommand(command, from: side)
            return true
        }
        return runFileCommand(command, from: side)
    }

    private func runFileCommand(_ command: PaneCommand, from side: Side) -> Bool {
        let pane = pane(side)
        switch command {
        case .copyToOtherPane, .moveToOtherPane:
            startTransfer(from: side, isMove: command == .moveToOtherPane)
        case .rename:
            startRename(in: pane)
        case .newFolder, .newFile:
            let isFolder = command == .newFolder
            // A selected folder gets the new item inside it; otherwise it goes into the folder the pane shows.
            prompt = .name(NameDraft(
                purpose: isFolder ? .newFolder : .newFile, provider: pane.provider,
                folder: pane.newItemFolder?.path ?? pane.path,
                name: isFolder
                    ? String(localized: "New Folder", bundle: .module)
                    : String(localized: "New File.txt", bundle: .module)
            ))
        case .trash:
            moveToTrash(from: pane)
        case .deletePermanently:
            let items = pane.operationTargets
            if !items.isEmpty {
                prompt = .deletion(DeletionDraft(
                    provider: pane.operationProvider,
                    items: items,
                    trashUnavailable: false
                ))
            }
        case .copyItems:
            copyToPasteboard(from: pane)
        case .paste, .moveHere:
            paste(into: pane, isMove: command == .moveHere)
        default:
            return false
        }
        return true
    }

    // MARK: Copy and move

    private func startTransfer(from side: Side, isMove: Bool) {
        let source = pane(side)
        let target = pane(side.other)
        let items = source.operationTargets
        guard !items.isEmpty else { return }
        prompt = .transfer(TransferDraft(
            isMove: isMove, source: source.operationProvider, items: items,
            destination: target.provider, destinationPath: target.path.string
        ))
    }

    /// Starts the copy or move with the destination the user confirmed. An existing folder receives
    /// the items; for a single item, a path in an existing folder also gives it a new name.
    /// Returns `false` (and shows why in the dialog) if the destination isn't usable.
    @discardableResult
    public func confirmTransfer(_ draft: TransferDraft, destination text: String) async -> Bool {
        var draft = draft
        draft.destinationPath = text
        do {
            let (folder, name) = try await resolveDestination(text, for: draft)
            let transfer = Transfer(
                from: draft.source, items: draft.items.map(\.path), to: draft.destination, folder: folder,
                targetName: name
            )
            let request: OperationRequest = draft.isMove ? .move(transfer) : .copy(transfer)
            prompt = nil
            await history.run(request)
            return true
        } catch {
            draft.error = error.localizedDescription
            prompt = .transfer(draft)
            return false
        }
    }

    private func resolveDestination(_ text: String, for draft: TransferDraft) async throws -> (VFSPath, String?) {
        let path = try VFSPath(text.trimmingCharacters(in: .whitespaces))
        if let item = try? await draft.destination.stat(path), item.kind == .directory {
            return (path, nil)
        }
        guard draft.items.count == 1, let parent = path.parent,
              let folder = try? await draft.destination.stat(parent), folder.kind == .directory
        else {
            throw VFSError.notFound(path)
        }
        return (parent, path.name)
    }

    // MARK: Names

    /// Creates or renames with the name the user typed. Returns `false` if the name is invalid.
    @discardableResult
    public func confirmName(_ draft: NameDraft, name: String) async -> Bool {
        await confirmName(draft, name: name, in: activePane)
    }

    /// ``confirmName(_:name:)`` for the pane the name was asked in, which may not be the active one.
    @discardableResult
    func confirmName(_ draft: NameDraft, name: String, in pane: PaneViewModel) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != "..",
              let target = try? draft.folder.appending(trimmed)
        else {
            var draft = draft
            draft.name = name
            draft.error = OperationError.invalidName(name).localizedDescription
            prompt = .name(draft)
            return false
        }
        prompt = nil
        let request: OperationRequest = switch draft.purpose {
        case .newFolder: .makeDirectory(Location(draft.provider, target))
        case .newFile: .makeFile(Location(draft.provider, target))
        case let .rename(item): .rename(Location(draft.provider, item.path), newName: trimmed)
        }
        // An item made inside a folder of the list is shown by opening that folder in place.
        if draft.createsItem, draft.folder != pane.path {
            pane.expand(draft.folder)
        }
        await history.run(request)
        // A rename committed by clicking another row must not pull the cursor back.
        if case let .rename(item) = draft.purpose, let cursor = pane.cursor, cursor != item.path {
            return true
        }
        // Reveal it once it is listed; harmless if the operation failed.
        pane.reveal(target)
        return true
    }

    // MARK: Trash and delete

    private func moveToTrash(from pane: PaneViewModel) {
        let items = pane.operationTargets
        guard !items.isEmpty else { return }
        let provider = pane.operationProvider
        guard provider.capabilities.contains(.trash) else {
            // Never fall back to deleting silently: ask first.
            prompt = .deletion(DeletionDraft(provider: provider, items: items, trashUnavailable: true))
            return
        }
        let request = OperationRequest.trash(provider, items.map(\.path))
        Task { await history.run(request) }
    }

    /// Deletes permanently after the user confirmed.
    public func confirmDeletion(_ draft: DeletionDraft) async {
        prompt = nil
        let request = OperationRequest.delete(draft.provider, draft.items.map(\.path))
        await history.run(request)
    }

    /// Closes the dialog without doing anything.
    public func dismissPrompt() {
        prompt = nil
    }

    // MARK: Clipboard

    private func copyToPasteboard(from pane: PaneViewModel) {
        let items = pane.operationTargets
        guard !items.isEmpty else { return }
        FilePasteboard.write(
            items,
            provider: pane.operationProvider.id,
            fileURL: { pane.previewURL?($0) },
            to: pasteboard
        )
    }

    private func paste(into pane: PaneViewModel, isMove: Bool) {
        guard let content = FilePasteboard.read(from: pasteboard),
              start(content, into: pane.path, of: pane, isMove: isMove)
        else {
            NSSound.beep()
            return
        }
    }

    /// Files dropped on the pane at `side`, into `folder` (the pane's folder or a folder row).
    func drop(_ content: FilePasteboard.Content, into folder: VFSPath, on side: Side, isMove: Bool) -> Bool {
        activate(side)
        return start(content, into: folder, of: pane(side), isMove: isMove)
    }

    /// Copies or moves pasted or dropped items. Returns `false` if their provider isn't known here.
    private func start(
        _ content: FilePasteboard.Content,
        into folder: VFSPath,
        of pane: PaneViewModel,
        isMove: Bool
    ) -> Bool {
        let source: (any FileSystemProvider)?
        let paths: [VFSPath]
        switch content {
        case let .items(providerID, items):
            source = [left, right].first { $0.operationProvider.id == providerID }?.operationProvider
                ?? fileURLProvider.flatMap { $0.id == providerID ? $0 : nil }
            paths = items
        case let .fileURLs(items):
            source = fileURLProvider
            paths = items
        }
        // A results pane is read-only: nothing can be pasted or dropped into it.
        guard let source, !pane.isResultsList else { return false }
        let transfer = Transfer(from: source, items: paths, to: pane.provider, folder: folder)
        if isMove, MoveSafety.isCopyThenDelete(from: source, to: pane.provider) {
            // Paste and drop have no dialog of their own, so this one asks before the move starts.
            prompt = .moveWarning(MoveWarningDraft(transfer: transfer))
            return true
        }
        let request: OperationRequest = isMove ? .move(transfer) : .copy(transfer)
        Task { await history.run(request) }
        return true
    }

    /// Starts a move the user confirmed after being told it is a copy and a delete.
    public func confirmMoveWarning(_ draft: MoveWarningDraft) async {
        prompt = nil
        await history.run(.move(draft.transfer))
    }
}

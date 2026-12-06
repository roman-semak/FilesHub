import Core
import VFS

/// Turns a finished operation into the operations that undo it, using its journal (ADR 0005).
///
/// Undo never deletes permanently: whatever an operation created goes to the Trash, so undoing by
/// mistake loses nothing. Where that isn't possible (no Trash), the creation isn't undone.
public enum UndoPlanner {
    /// The requests that reverse `request`, given what its run changed. Empty if nothing can be undone.
    public static func inverse(of request: OperationRequest, journal: [JournalEntry]) -> [OperationRequest] {
        switch request {
        case let .copy(transfer):
            trash(created(journal), in: transfer.destination)
        case let .makeDirectory(location), let .makeFile(location):
            trash(created(journal), in: location.provider)
        case let .createArchive(job):
            trash(created(journal), in: job.destination)
        case let .move(transfer):
            moves(journal, from: transfer.destination, to: transfer.source)
        case let .rename(location, _):
            journal.compactMap { entry in
                guard case let .moved(from, to) = entry else { return nil }
                return .rename(Location(location.provider, to), newName: from.name)
            }
        case let .batchRename(batch):
            batchInverse(batch, journal: journal)
        case let .trash(provider, _):
            journal.compactMap { entry in
                guard case let .trashed(original, location?) = entry, let parent = original.parent else { return nil }
                let transfer = Transfer(
                    from: provider, items: [location], to: provider, folder: parent,
                    targetName: location.name == original.name ? nil : original.name
                )
                return .move(transfer)
            }
        case .delete:
            []
        }
    }

    /// The whole batch back as one batch, so swaps undo as swaps and the undo is one step too.
    private static func batchInverse(_ batch: BatchRename, journal: [JournalEntry]) -> [OperationRequest] {
        let entries: [BatchRename.Entry] = journal.compactMap { entry in
            guard case let .moved(from, to) = entry else { return nil }
            return BatchRename.Entry(path: to, newName: from.name)
        }
        return entries.isEmpty ? [] : [.batchRename(BatchRename(provider: batch.provider, entries: entries))]
    }

    private static func created(_ journal: [JournalEntry]) -> [VFSPath] {
        journal.compactMap { entry in
            if case let .created(path) = entry {
                return path
            }
            return nil
        }
    }

    private static func trash(_ paths: [VFSPath], in provider: any FileSystemProvider) -> [OperationRequest] {
        guard !paths.isEmpty, provider.capabilities.contains(.trash) else { return [] }
        return [.trash(provider, paths)]
    }

    /// Moves every moved item back. Items that kept their name and share folders travel together.
    private static func moves(
        _ journal: [JournalEntry],
        from current: any FileSystemProvider,
        to original: any FileSystemProvider
    ) -> [OperationRequest] {
        var groups: [VFSPath: [VFSPath]] = [:]
        var order: [VFSPath] = []
        var renamed: [OperationRequest] = []
        for entry in journal {
            guard case let .moved(from, to) = entry, let folder = from.parent else { continue }
            if from.name != to.name {
                renamed.append(.move(Transfer(
                    from: current,
                    items: [to],
                    to: original,
                    folder: folder,
                    targetName: from.name
                )))
                continue
            }
            if groups[folder] == nil {
                order.append(folder)
            }
            groups[folder, default: []].append(to)
        }
        let grouped = order.map { folder in
            OperationRequest.move(Transfer(from: current, items: groups[folder] ?? [], to: original, folder: folder))
        }
        return grouped + renamed
    }
}

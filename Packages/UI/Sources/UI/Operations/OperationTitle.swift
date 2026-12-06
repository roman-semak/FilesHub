import Core
import Operations

/// The line the operations list shows for a request.
enum OperationTitle {
    static func make(for request: OperationRequest) -> String {
        switch request {
        case let .copy(transfer):
            transferTitle(transfer, isMove: false)
        case let .move(transfer):
            transferTitle(transfer, isMove: true)
        case let .rename(location, newName):
            String(localized: "Rename “\(location.path.name)” to “\(newName)”", bundle: .module)
        case let .batchRename(batch):
            String(localized: "Rename \(batch.entries.count) items", bundle: .module)
        case let .makeDirectory(location):
            String(localized: "New folder “\(location.path.name)”", bundle: .module)
        case let .makeFile(location):
            String(localized: "New file “\(location.path.name)”", bundle: .module)
        case let .trash(_, paths):
            removalTitle(paths, isTrash: true)
        case let .delete(_, paths):
            removalTitle(paths, isTrash: false)
        case let .createArchive(job):
            String(localized: "Create archive “\(job.target.name)”", bundle: .module)
        }
    }

    private static func removalTitle(_ paths: [VFSPath], isTrash: Bool) -> String {
        if paths.count == 1 {
            let name = paths[0].name
            if isTrash {
                return String(localized: "Move “\(name)” to Trash", bundle: .module)
            }
            return String(localized: "Delete “\(name)”", bundle: .module)
        }
        if isTrash {
            return String(localized: "Move \(paths.count) items to Trash", bundle: .module)
        }
        return String(localized: "Delete \(paths.count) items", bundle: .module)
    }

    private static func transferTitle(_ transfer: Transfer, isMove: Bool) -> String {
        let folder = transfer.folder.isRoot ? "/" : transfer.folder.name
        if transfer.items.count == 1 {
            let name = transfer.items[0].name
            return isMove
                ? String(localized: "Move “\(name)” to “\(folder)”", bundle: .module)
                : String(localized: "Copy “\(name)” to “\(folder)”", bundle: .module)
        }
        let count = transfer.items.count
        return isMove
            ? String(localized: "Move \(count) items to “\(folder)”", bundle: .module)
            : String(localized: "Copy \(count) items to “\(folder)”", bundle: .module)
    }
}

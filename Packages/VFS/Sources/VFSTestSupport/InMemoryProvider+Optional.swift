import Core
import Foundation
import VFS

extension InMemoryProvider: TrashingProvider {
    /// Where trashed items go. It's an ordinary visible folder, like `~/.Trash` on disk.
    public static let trashFolder: VFSPath = (try? VFSPath("/.Trash")) ?? .root

    public func trash(_ path: VFSPath) throws -> VFSPath? {
        guard !path.isRoot, nodes[path] != nil else { throw VFSError.notFound(path) }
        guard !path.hasPrefix(Self.trashFolder) else { throw VFSError.unsupported("trash inside the Trash") }
        if nodes[Self.trashFolder] == nil {
            nodes[Self.trashFolder] = .directory(created: .now)
        }
        // Like Finder: "a.txt" becomes "a.txt 2" when the Trash already has one.
        var target = try Self.trashFolder.appending(path.name)
        var counter = 2
        while nodes[target] != nil {
            target = try Self.trashFolder.appending("\(path.name) \(counter)")
            counter += 1
        }
        relocate(path, to: target)
        return target
    }
}

extension InMemoryProvider: NativeCopyingProvider {
    public func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) throws {
        let data = try fileData(from)
        try checkCanCreateFile(at: to, overwrite: options.overwrite)
        // Report in chunks like a real copy, so cancellation mid-way can be tested.
        var copied = 0
        repeat {
            copied = min(copied + chunkSize, data.count)
            progress(Int64(copied))
            try Task.checkCancellation()
        } while copied < data.count
        let modified: Date? = if case let .file(_, date) = nodes[from] {
            date
        } else {
            nil
        }
        try commit(
            data,
            to: to,
            options: WriteOptions(overwrite: options.overwrite, modified: options.modified ?? modified)
        )
    }
}

extension InMemoryProvider: AnnotatingProvider {
    /// Attaches `annotation` to the item at `path` (or removes its note with `nil`), so tests can
    /// fake a provider that warns about items.
    public func annotate(_ path: VFSPath, with annotation: ItemAnnotation?) {
        notes[path] = annotation
    }

    public func annotations(for items: [FileItem]) -> [VFSPath: ItemAnnotation] {
        guard !notes.isEmpty else { return [:] }
        var result: [VFSPath: ItemAnnotation] = [:]
        for item in items {
            result[item.path] = notes[item.path]
        }
        return result
    }
}

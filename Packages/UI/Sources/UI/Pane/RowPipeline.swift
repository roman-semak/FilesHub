import Core

/// Holds a pane's entries and produces sorted rows and diffs. It is an `actor`, so the
/// expensive work (sorting 100k items, diffing) runs off the main actor. The pane creates a new
/// pipeline for every folder it opens, so a stale load can never write into the current one.
///
/// Sorting is incremental: the pipeline keeps the last sorted rows and only merges in what changed
/// since then. A folder that streams in 200 batches therefore costs about one full sort in total,
/// no matter how often partial results are published.
///
/// Tree mode: expanded subfolders keep their own small entry groups. The output is the sorted
/// top level with each expanded folder's sorted children spliced in right after it.
actor RowPipeline {
    /// The folder the pane shows; its direct children are the top level.
    let root: VFSPath
    private var items: [VFSPath: FileItem] = [:]
    /// Sorted top-level rows.
    private var rows: [FileItem] = []
    /// The last output (top level plus expanded children), which the next diff is computed against.
    private var output: [FileItem] = []
    private var sequence = 0
    /// Entries of expanded subfolders, by folder.
    private var children: [VFSPath: [VFSPath: FileItem]] = [:]

    /// The order and filter `rows` was built with; `nil` means the next call must sort from scratch.
    private var rowsKey: RowsKey?
    /// Entries added or replaced since `rows` was built.
    private var pending: [VFSPath: FileItem] = [:]
    /// Paths whose old version must leave `rows` (removed or replaced).
    private var stale: Set<VFSPath> = []
    /// Computed folder sizes. Kept separately so a watcher refresh of a folder doesn't drop its size.
    private var folderSizes: [VFSPath: Int64] = [:]

    init(root: VFSPath = .root) {
        self.root = root
    }

    /// Adds or replaces top-level entries (a `list` batch).
    func add(_ batch: [FileItem]) {
        for listed in batch {
            // Most panes never compute sizes; skip the lookup then (it would hash 100k paths per load).
            let item = folderSizes.isEmpty || listed.kind != .directory
                ? listed
                : folderSizes[listed.path].map { listed.withFolderSize($0) } ?? listed
            if items.updateValue(item, forKey: item.path) != nil {
                stale.insert(item.path)
            }
            pending[item.path] = item
        }
    }

    /// Shows `bytes` as the size of the folder at `path` from now on.
    func setFolderSize(_ bytes: Int64, for path: VFSPath) {
        folderSizes[path] = bytes
        if let item = items[path] {
            add([item])
        } else if let parent = path.parent, let item = children[parent]?[path] {
            children[parent]?[path] = item.withFolderSize(bytes)
        }
    }

    /// Replaces all entries (a full re-list after a rescan).
    func replaceAll(_ all: [FileItem]) {
        let sized = all.map { item in folderSizes[item.path].map { item.withFolderSize($0) } ?? item }
        items = Dictionary(sized.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
        invalidate()
    }

    /// Applies watcher results. Each path goes to the top level or to its expanded parent's group;
    /// paths in folders that aren't shown are ignored.
    func apply(upserts: [FileItem], removals: [VFSPath]) {
        for path in removals {
            if path.parent == root {
                if items.removeValue(forKey: path) != nil {
                    stale.insert(path)
                    pending[path] = nil
                }
            } else if let parent = path.parent {
                children[parent]?[path] = nil
            }
            removeChildren(of: path)
        }
        add(upserts.filter { $0.path.parent == root })
        for item in upserts where item.path.parent != root {
            if let parent = item.path.parent, children[parent] != nil {
                children[parent]?[item.path] = sized(item)
            }
        }
    }

    /// Sets the entries of an expanded subfolder.
    func setChildren(_ entries: [FileItem], of folder: VFSPath) {
        children[folder] = Dictionary(entries.map { ($0.path, sized($0)) }, uniquingKeysWith: { _, last in last })
    }

    /// Forgets the entries of `folder` and of every folder inside it (collapse).
    func removeChildren(of folder: VFSPath) {
        guard !children.isEmpty else { return }
        for key in children.keys where key.hasPrefix(folder) {
            children[key] = nil
        }
    }

    private func sized(_ item: FileItem) -> FileItem {
        guard item.kind == .directory, let bytes = folderSizes[item.path] else { return item }
        return item.withFolderSize(bytes)
    }

    /// Sorts, filters and diffs against the previous result. `sequence` increases with every call,
    /// so the caller can tell whether results reached it in order.
    func makeRows(order: FileSortOrder, showsHidden: Bool, expanded: Set<VFSPath> = []) -> SortedRows {
        let key = RowsKey(order: order, showsHidden: showsHidden)
        let newRows: [FileItem]
        if rowsKey == key {
            let kept = stale.isEmpty ? rows : rows.filter { !stale.contains($0.path) }
            let added = pending.values.filter { showsHidden || !$0.isHidden }
            newRows = order.merging(added, into: kept)
        } else {
            let visible = showsHidden ? Array(items.values) : items.values.filter { !$0.isHidden }
            newRows = order.sorted(visible)
        }
        rows = newRows
        rowsKey = key
        pending = [:]
        stale = []
        let flat = expanded.isEmpty || children.isEmpty
            ? newRows
            : flatten(newRows, order: order, showsHidden: showsHidden, expanded: expanded)
        let diff = RowDiff.between(output, flat)
        output = flat
        sequence += 1
        return SortedRows(sequence: sequence, rows: flat, diff: diff)
    }

    /// Splices each expanded folder's sorted children in after it, depth first.
    private func flatten(
        _ top: [FileItem],
        order: FileSortOrder,
        showsHidden: Bool,
        expanded: Set<VFSPath>
    ) -> [FileItem] {
        var result: [FileItem] = []
        result.reserveCapacity(top.count)
        func append(_ item: FileItem) {
            result.append(item)
            guard expanded.contains(item.path), let group = children[item.path] else { return }
            let visible = showsHidden ? Array(group.values) : group.values.filter { !$0.isHidden }
            for child in order.sorted(visible) {
                append(child)
            }
        }
        for item in top {
            append(item)
        }
        return result
    }

    private func invalidate() {
        rowsKey = nil
        pending = [:]
        stale = []
    }
}

/// What a set of sorted rows depends on besides the entries themselves.
private struct RowsKey: Equatable {
    let order: FileSortOrder
    let showsHidden: Bool
}

/// One result of ``RowPipeline/makeRows(order:showsHidden:expanded:)``.
struct SortedRows: Sendable {
    /// Position in the pipeline's output order.
    let sequence: Int
    /// Rows in display order.
    let rows: [FileItem]
    /// Difference from the pipeline's previous result.
    let diff: RowDiff
}

private extension FileItem {
    /// A copy with `bytes` as its size, if this is a folder.
    func withFolderSize(_ bytes: Int64) -> FileItem {
        guard kind == .directory else { return self }
        return FileItem(
            path: path,
            kind: kind,
            size: bytes,
            modified: modified,
            created: created,
            permissions: permissions,
            isHidden: isHidden,
            symlinkTarget: symlinkTarget
        )
    }
}

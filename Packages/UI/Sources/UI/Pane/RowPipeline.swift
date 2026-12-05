import Core

/// Holds a pane's entries and produces sorted rows and diffs. It is an `actor`, so the
/// expensive work (sorting 100k items, diffing) runs off the main actor. The pane creates a new
/// pipeline for every folder it opens, so a stale load can never write into the current one.
///
/// Sorting is incremental: the pipeline keeps the last sorted rows and only merges in what changed
/// since then. A folder that streams in 200 batches therefore costs about one full sort in total,
/// no matter how often partial results are published.
actor RowPipeline {
    private var items: [VFSPath: FileItem] = [:]
    private var rows: [FileItem] = []
    private var sequence = 0

    /// The order and filter `rows` was built with; `nil` means the next call must sort from scratch.
    private var rowsKey: RowsKey?
    /// Entries added or replaced since `rows` was built.
    private var pending: [VFSPath: FileItem] = [:]
    /// Paths whose old version must leave `rows` (removed or replaced).
    private var stale: Set<VFSPath> = []
    /// Computed folder sizes. Kept separately so a watcher refresh of a folder doesn't drop its size.
    private var folderSizes: [VFSPath: Int64] = [:]

    /// Adds or replaces entries (a `list` batch).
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
        }
    }

    /// Replaces all entries (a full re-list after a rescan).
    func replaceAll(_ all: [FileItem]) {
        let sized = all.map { item in folderSizes[item.path].map { item.withFolderSize($0) } ?? item }
        items = Dictionary(sized.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
        invalidate()
    }

    /// Applies watcher results.
    func apply(upserts: [FileItem], removals: [VFSPath]) {
        for path in removals where items.removeValue(forKey: path) != nil {
            stale.insert(path)
            pending[path] = nil
        }
        add(upserts)
    }

    /// Sorts, filters and diffs against the previous result. `sequence` increases with every call,
    /// so the caller can tell whether results reached it in order.
    func makeRows(order: FileSortOrder, showsHidden: Bool) -> SortedRows {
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
        let diff = RowDiff.between(rows, newRows)
        rows = newRows
        rowsKey = key
        pending = [:]
        stale = []
        sequence += 1
        return SortedRows(sequence: sequence, rows: newRows, diff: diff)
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

/// One result of ``RowPipeline/makeRows(order:showsHidden:)``.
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

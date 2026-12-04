import Core

/// Holds a pane's unsorted entries and produces sorted rows and diffs. It is an `actor`, so the
/// expensive work (sorting 100k items, diffing) runs off the main actor. The pane creates a new
/// pipeline for every folder it opens, so a stale load can never write into the current one.
actor RowPipeline {
    private var items: [VFSPath: FileItem] = [:]
    private var rows: [FileItem] = []
    private var sequence = 0

    /// Adds or replaces entries (a `list` batch).
    func add(_ batch: [FileItem]) {
        for item in batch {
            items[item.path] = item
        }
    }

    /// Replaces all entries (a full re-list after a rescan).
    func replaceAll(_ all: [FileItem]) {
        items = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// Applies watcher results.
    func apply(upserts: [FileItem], removals: [VFSPath]) {
        for path in removals {
            items[path] = nil
        }
        add(upserts)
    }

    /// Sorts, filters and diffs against the previous result. `sequence` increases with every call,
    /// so the caller can tell whether results reached it in order.
    func makeRows(order: FileSortOrder, showsHidden: Bool) -> SortedRows {
        let visible = showsHidden ? Array(items.values) : items.values.filter { !$0.isHidden }
        let newRows = order.sorted(visible)
        let diff = RowDiff.between(rows, newRows)
        rows = newRows
        sequence += 1
        return SortedRows(sequence: sequence, rows: newRows, diff: diff)
    }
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

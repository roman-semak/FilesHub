import Core
import Foundation

extension FileSortOrder {
    /// Merges unsorted `newItems` into `sorted`, which must already be in this order.
    ///
    /// The result equals `sorted(sorted + newItems)`, but it costs about `m · log n` comparisons
    /// instead of `(n + m) · log(n + m)` (or `n + m` when the batch is big). That matters because
    /// the name comparison (`localizedStandardCompare`) is slow: re-sorting 100k names takes about a
    /// second, while a folder streams in batches of 500.
    func merging(_ newItems: [FileItem], into sorted: [FileItem]) -> [FileItem] {
        guard !newItems.isEmpty else { return sorted }
        let batch = keyed(newItems).sorted(by: areInIncreasingOrder)
        guard !sorted.isEmpty else { return batch.map { newItems[$0.index] } }
        let sortedKeys = keyed(sorted)

        // A big batch is cheaper to merge by walking both arrays (n + m comparisons); a small one by
        // binary-searching each insertion point (m · log n comparisons).
        if Double(batch.count) * log2(Double(sorted.count)) > Double(sorted.count + batch.count) {
            return linearMerge(batch, from: newItems, into: sortedKeys, from: sorted)
        }
        var result: [FileItem] = []
        result.reserveCapacity(sorted.count + batch.count)
        var start = sorted.startIndex
        for key in batch {
            // The batch is sorted, so each insertion point is at or after the previous one.
            let index = insertionIndex(of: key, in: sortedKeys, from: start)
            result.append(contentsOf: sorted[start ..< index])
            result.append(newItems[key.index])
            start = index
        }
        result.append(contentsOf: sorted[start...])
        return result
    }

    /// Merges by walking both arrays. Keys' indices point into the matching item arrays; `sortedKeys`
    /// is in the same order as `sorted`.
    private func linearMerge(
        _ batch: [Keyed],
        from newItems: [FileItem],
        into sortedKeys: [Keyed],
        from sorted: [FileItem]
    ) -> [FileItem] {
        var result: [FileItem] = []
        result.reserveCapacity(sorted.count + batch.count)
        var left = sorted.startIndex
        var right = batch.startIndex
        while left < sorted.endIndex, right < batch.endIndex {
            if areInIncreasingOrder(batch[right], sortedKeys[left]) {
                result.append(newItems[batch[right].index])
                right += 1
            } else {
                result.append(sorted[left])
                left += 1
            }
        }
        result.append(contentsOf: sorted[left...])
        result.append(contentsOf: batch[right...].lazy.map { newItems[$0.index] })
        return result
    }

    /// Binary search for the first element of `sorted[from...]` that `item` sorts before.
    private func insertionIndex(of item: Keyed, in sorted: [Keyed], from: Int) -> Int {
        var low = from
        var high = sorted.endIndex
        while low < high {
            let mid = low + (high - low) / 2
            if areInIncreasingOrder(sorted[mid], item) {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}

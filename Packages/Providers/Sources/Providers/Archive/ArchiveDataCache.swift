import Core
import Foundation
import os

/// Contents of small files already decompressed from one archive.
///
/// Reading an entry means decompressing everything before it, so reading the same small file
/// twice (Quick Look, then copy) would pay that twice. Files up to ``maxEntrySize`` are kept,
/// up to ``capacity`` bytes in total; the oldest go first.
final class ArchiveDataCache: Sendable {
    /// Largest file that is cached.
    let maxEntrySize: Int
    /// Most bytes kept in total.
    let capacity: Int

    private struct State {
        var entries: [VFSPath: Data] = [:]
        var order: [VFSPath] = []
        var total = 0
    }

    /// The lock makes it usable from any task without an actor hop (`Mutex` would need macOS 15).
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(maxEntrySize: Int = 1 << 20, capacity: Int = 32 << 20) {
        self.maxEntrySize = maxEntrySize
        self.capacity = capacity
    }

    func data(for path: VFSPath) -> Data? {
        state.withLock { $0.entries[path] }
    }

    func store(_ data: Data, for path: VFSPath) {
        guard data.count <= maxEntrySize else { return }
        let capacity = capacity
        state.withLock { state in
            guard state.entries[path] == nil else { return }
            state.entries[path] = data
            state.order.append(path)
            state.total += data.count
            while state.total > capacity, !state.order.isEmpty {
                let oldest = state.order.removeFirst()
                state.total -= state.entries.removeValue(forKey: oldest)?.count ?? 0
            }
        }
    }
}

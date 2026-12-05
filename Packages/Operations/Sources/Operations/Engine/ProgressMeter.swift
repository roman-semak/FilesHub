import Core
import os

/// Collects progress from the engine and from provider callbacks (which may arrive on any thread)
/// and emits throttled ``OperationProgress`` snapshots.
///
/// It is a class guarded by a lock rather than an actor because `NativeCopyingProvider` reports
/// progress from a synchronous callback, which can't `await`.
final class ProgressMeter: Sendable {
    private struct State {
        var progress = OperationProgress()
        /// Bytes of finished files.
        var doneBytes: Int64 = 0
        /// Bytes of the file being copied.
        var fileBytes: Int64 = 0
        var lastEmit: ContinuousClock.Instant?
        var samples: [(time: ContinuousClock.Instant, bytes: Int64)] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let emit: @Sendable (OperationProgress) -> Void
    private let interval: Duration

    /// - Parameter interval: minimum time between snapshots (~10 per second by default).
    init(interval: Duration = .milliseconds(100), emit: @escaping @Sendable (OperationProgress) -> Void) {
        self.interval = interval
        self.emit = emit
    }

    var snapshot: OperationProgress {
        state.withLock { $0.progress }
    }

    func planning(items: Int, bytes: Int64) {
        update { $0.progress.totalItems = items
            $0.progress.totalBytes = bytes
        }
    }

    func start(items: Int, bytes: Int64) {
        update(force: true) {
            $0.progress.phase = .running
            $0.progress.totalItems = items
            $0.progress.totalBytes = bytes
        }
    }

    /// More work appeared while running (a folder merge, a cross-volume move fallback).
    func addTotals(items: Int, bytes: Int64) {
        update {
            $0.progress.totalItems += items
            $0.progress.totalBytes += bytes
        }
    }

    func setCurrent(_ path: VFSPath) {
        update { $0.progress.currentItem = path }
    }

    /// Bytes copied so far of the current file. Set it to 0 when the file is retried.
    func setFileBytes(_ bytes: Int64) {
        update { $0.fileBytes = bytes }
    }

    /// One item is done (copied, skipped…). `bytes` is its full planned size.
    func finishItem(bytes: Int64) {
        update {
            $0.fileBytes = 0
            $0.doneBytes += bytes
            $0.progress.completedItems += 1
        }
    }

    func finish() {
        update(force: true) {
            $0.progress.phase = .finished
            $0.progress.currentItem = nil
            $0.progress.bytesPerSecond = nil
        }
    }

    private func update(force: Bool = false, _ change: @Sendable (inout State) -> Void) {
        let interval = interval
        let snapshot: OperationProgress? = state.withLock { state in
            change(&state)
            state.progress.completedBytes = state.doneBytes + state.fileBytes
            let now = ContinuousClock.now
            if !force, let last = state.lastEmit, now - last < interval {
                return nil
            }
            state.lastEmit = now
            Self.updateSpeed(&state, now: now)
            return state.progress
        }
        if let snapshot {
            emit(snapshot)
        }
    }

    /// Speed over the last few seconds, so it reacts to changes but doesn't jump on every chunk.
    private static func updateSpeed(_ state: inout State, now: ContinuousClock.Instant) {
        state.samples.append((now, state.progress.completedBytes))
        state.samples.removeAll { now - $0.time > .seconds(3) }
        guard let first = state.samples.first, state.progress.phase == .running else { return }
        let elapsed = (now - first.time) / .seconds(1)
        if elapsed >= 0.5 {
            state.progress.bytesPerSecond = Double(state.progress.completedBytes - first.bytes) / elapsed
        }
    }
}

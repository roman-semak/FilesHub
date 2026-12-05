import os

/// A thread-safe "stop" flag that curl's progress callback polls on its thread.
final class CancelFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    var isSet: Bool {
        state.withLock { $0 }
    }

    func set() {
        state.withLock { $0 = true }
    }
}

/// Holds a faulted call until the test opens it, whatever happens to the calling task: like a
/// request to a server that stopped answering, which doesn't react to cancellation.
public actor FaultGate {
    /// Whether a call held here has had its task cancelled.
    public private(set) var isCancelled = false
    /// Whether a call has arrived at the gate.
    public private(set) var isReached = false
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Creates a closed gate.
    public init() {}

    /// Lets the held calls, and all later ones, go on.
    public func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }

    func hold() async {
        isReached = true
        await withTaskCancellationHandler {
            if !isOpen {
                await withCheckedContinuation { waiters.append($0) }
            }
        } onCancel: {
            Task { await self.noteCancellation() }
        }
    }

    private func noteCancellation() {
        isCancelled = true
    }
}

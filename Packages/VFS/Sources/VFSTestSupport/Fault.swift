import Core
import VFS

/// A failure to inject with ``FaultyProvider``.
public struct Fault: Sendable {
    /// The provider call a fault applies to.
    public enum Operation: Hashable, Sendable {
        case list, stat, makeDirectory, move, delete, trash, copy
        /// The answer to a `move` that was carried out: a fault here is a lost or late reply.
        case moveReply
        /// One chunk of `read` output.
        case readChunk
        /// Opening a writer.
        case write
        /// One `FileWriter.write` chunk.
        case writeChunk
        /// `FileWriter.commit`.
        case commit
    }

    /// What happens when the fault triggers.
    public enum Effect: Sendable {
        /// The call throws this error.
        case fail(VFSError)
        /// The call never returns until its task is cancelled. Use it to test cancellation mid-way.
        case hang
        /// The call ignores cancellation and goes on once the test opens the gate.
        case hold(FaultGate)
    }

    /// The call to intercept.
    public var operation: Operation
    /// Only calls on this path (the source, for `move` and `copy`). `nil` matches any path.
    public var path: VFSPath?
    /// How many matching calls succeed before the fault triggers.
    public var after: Int
    /// How many times it triggers; later calls succeed again (handy for "retry" tests).
    public var times: Int
    /// What happens.
    public var effect: Effect

    /// Creates a fault. By default it triggers on the first matching call and on every call after it.
    public init(
        _ operation: Operation,
        path: VFSPath? = nil,
        after: Int = 0,
        times: Int = .max,
        effect: Effect = .fail(.permissionDenied(.root))
    ) {
        self.operation = operation
        self.path = path
        self.after = after
        self.times = times
        self.effect = effect
    }
}

/// Counts calls and decides which ones fail. An actor, so concurrent calls count correctly.
actor FaultLedger {
    private var faults: [Fault]
    private var seen: [Int] // matching calls per fault
    private var calls: [Fault.Operation: Int] = [:]

    init(_ faults: [Fault]) {
        self.faults = faults
        seen = Array(repeating: 0, count: faults.count)
    }

    func callCount(_ operation: Fault.Operation) -> Int {
        calls[operation, default: 0]
    }

    /// Records a call and returns the effect to apply, if a fault triggers.
    func record(_ operation: Fault.Operation, path: VFSPath) -> Fault.Effect? {
        calls[operation, default: 0] += 1
        for index in faults.indices where faults[index].operation == operation {
            let fault = faults[index]
            guard fault.path == nil || fault.path == path else { continue }
            seen[index] += 1
            let ordinal = seen[index] - fault.after // 1 = the first triggering call
            if ordinal >= 1, ordinal <= fault.times {
                return fault.effect
            }
        }
        return nil
    }
}

extension Fault.Effect {
    /// Applies the effect: throws, or waits until cancelled (then throws `CancellationError`).
    func apply() async throws {
        switch self {
        case let .fail(error):
            throw error
        case .hang:
            while true {
                try await Task.sleep(for: .seconds(3600))
            }
        case let .hold(gate):
            await gate.hold()
        }
    }
}

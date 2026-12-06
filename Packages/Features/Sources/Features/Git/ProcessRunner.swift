import Foundation
import os

/// What a finished process returned.
struct ProcessOutput: Sendable {
    /// The exit status.
    var status: Int32
    /// Everything written to standard output.
    var output: Data
}

/// Runs a command line tool without blocking a thread while it runs.
///
/// `Process` reports through callbacks on its own threads; this bridges them to `async`.
/// Standard output is drained as it arrives (a full pipe would block the child forever).
/// Cancelling the calling task, or the timeout, terminates the process.
enum ProcessRunner {
    static func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: Duration
    ) async throws -> ProcessOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let run = RunState(process)
        let timer = Task {
            try await Task.sleep(for: timeout)
            run.stop(.timedOut)
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                run.start(continuation: continuation, pipe: pipe)
            }
        } onCancel: {
            run.stop(.cancelled)
        }
    }
}

/// Shared state of one run, touched from `Process`'s callback threads, the timer and cancellation.
///
/// `@unchecked Sendable`: every access to the mutable state goes through the lock. `Process` itself
/// isn't `Sendable`, but `terminate()` may be called from any thread.
private final class RunState: @unchecked Sendable {
    enum Stop {
        case cancelled
        case timedOut
    }

    private struct State {
        var output = Data()
        var isOutputClosed = false
        var status: Int32?
        var isRunning = false
        var stop: Stop?
        var continuation: CheckedContinuation<ProcessOutput, Error>?
    }

    private let process: Process
    private let lock = OSAllocatedUnfairLock(initialState: State())

    init(_ process: Process) {
        self.process = process
    }

    func start(continuation: CheckedContinuation<ProcessOutput, Error>, pipe: Pipe) {
        let alreadyStopped = lock.withLock { state in
            state.continuation = continuation
            return state.stop != nil
        }
        guard !alreadyStopped else {
            finish()
            return
        }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                // End of file: the child closed its output (it exited).
                handle.readabilityHandler = nil
                self?.lock.withLock { $0.isOutputClosed = true }
                self?.finish()
            } else {
                self?.lock.withLock { $0.output.append(data) }
            }
        }
        process.terminationHandler = { [weak self] process in
            self?.lock.withLock { $0.status = process.terminationStatus }
            self?.finish()
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            let pending = lock.withLock { state in
                defer { state.continuation = nil }
                return state.continuation
            }
            pending?.resume(throwing: GitError.launchFailed(reason: error.localizedDescription))
            return
        }
        let stopNow = lock.withLock { state in
            state.isRunning = true
            return state.stop != nil
        }
        if stopNow {
            process.terminate()
        }
    }

    /// Cancellation or timeout: terminate the process (if it runs yet), and fail the run.
    func stop(_ reason: Stop) {
        let isRunning = lock.withLock { state in
            if state.stop == nil {
                state.stop = reason
            }
            return state.isRunning && state.status == nil
        }
        if isRunning {
            process.terminate()
        }
        finish()
    }

    /// Resumes the caller once: as soon as it was stopped, or when the process exited and its
    /// output is fully read.
    private func finish() {
        let result: (CheckedContinuation<ProcessOutput, Error>, Result<ProcessOutput, Error>)? = lock
            .withLock { state in
                guard let continuation = state.continuation else { return nil }
                let result: Result<ProcessOutput, Error>
                switch state.stop {
                case .cancelled: result = .failure(CancellationError())
                case .timedOut: result = .failure(GitError.timedOut)
                case nil:
                    guard state.isOutputClosed, let status = state.status else { return nil }
                    result = .success(ProcessOutput(status: status, output: state.output))
                }
                state.continuation = nil
                return (continuation, result)
            }
        if let (continuation, value) = result {
            continuation.resume(with: value)
        }
    }
}

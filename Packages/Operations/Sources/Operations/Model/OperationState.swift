/// The life cycle of a queued operation.
public enum OperationState: Sendable {
    /// Waiting for a free slot in the queue.
    case queued
    /// Planning or running.
    case running
    /// Paused by the user; resumes where it stopped.
    case paused
    /// Finished. `skipped` counts items the user chose to skip.
    case completed(skipped: Int)
    /// Cancelled by the user, or stopped from a conflict or error dialog.
    case cancelled
    /// Stopped by an error.
    case failed(OperationError)

    /// `true` once the operation can no longer change.
    public var isFinished: Bool {
        switch self {
        case .queued, .running, .paused: false
        case .completed, .cancelled, .failed: true
        }
    }
}

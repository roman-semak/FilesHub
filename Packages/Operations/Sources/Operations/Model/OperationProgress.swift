import Core

/// A snapshot of an operation's progress. Value type: the UI gets copies, never shared state.
public struct OperationProgress: Sendable, Equatable {
    /// What the operation is doing.
    public enum Phase: Sendable, Equatable {
        /// Walking the sources to count items and bytes. Totals still grow.
        case planning
        /// Doing the work. Totals are final.
        case running
        /// Done, successfully or not.
        case finished
    }

    /// The current phase.
    public var phase: Phase = .planning
    /// Items (files, folders) the operation handles.
    public var totalItems = 0
    /// Items done, including skipped ones.
    public var completedItems = 0
    /// Bytes of file data to transfer.
    public var totalBytes: Int64 = 0
    /// Bytes transferred so far.
    public var completedBytes: Int64 = 0
    /// The item being worked on.
    public var currentItem: VFSPath?
    /// Recent transfer speed, if known.
    public var bytesPerSecond: Double?

    /// Creates an empty progress.
    public init() {}

    /// 0…1, by bytes when there are any, otherwise by items. `nil` while planning.
    public var fractionCompleted: Double? {
        guard phase != .planning else { return nil }
        if totalBytes > 0 {
            return min(1, Double(completedBytes) / Double(totalBytes))
        }
        return totalItems > 0 ? min(1, Double(completedItems) / Double(totalItems)) : 1
    }

    /// Estimated time left, from the current speed. `nil` when unknown.
    public var estimatedTimeRemaining: Duration? {
        guard phase == .running, let speed = bytesPerSecond, speed > 0, totalBytes > completedBytes else {
            return nil
        }
        return .seconds(Double(totalBytes - completedBytes) / speed)
    }
}

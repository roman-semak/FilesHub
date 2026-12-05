import Foundation
import Operations

/// One row of the operations list: a queued, running or finished operation.
public struct OperationItem: Identifiable, Sendable {
    /// The queue's id for the operation.
    public let id: UUID
    /// What it does, for the list ("Copying 3 items to “Documents”").
    public let title: String
    /// Where it is in its life cycle.
    public var state: OperationState = .queued
    /// Latest progress.
    public var progress = OperationProgress()
    /// What it changed, once finished.
    public var result: OperationResult?

    /// `true` while queued, running or paused.
    public var isActive: Bool {
        !state.isFinished
    }

    /// `true` while paused.
    public var isPaused: Bool {
        if case .paused = state {
            return true
        }
        return false
    }
}

/// A question an operation is waiting on. The window shows the first one as a sheet.
public struct OperationQuestion: Identifiable {
    /// The kind of question.
    public enum Kind {
        /// The destination exists.
        case conflict(Conflict)
        /// An item failed.
        case failure(ItemFailure)
    }

    /// Unique per question.
    public let id: UUID
    /// The question.
    public let kind: Kind
}

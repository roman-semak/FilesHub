import Core
import VFS

/// The destination of an item already exists.
public struct Conflict: Sendable {
    /// The item being copied or moved.
    public var source: FileItem
    /// What is already at the destination.
    public var existing: FileItem
    /// `false` when replacing is not offered: a file and a folder can't replace each other.
    public var canReplace: Bool

    /// Creates a conflict.
    public init(source: FileItem, existing: FileItem) {
        self.source = source
        self.existing = existing
        canReplace = source.kind != .directory && existing.kind != .directory
    }
}

/// The user's answer to a ``Conflict``.
public struct ConflictDecision: Sendable, Equatable {
    /// What to do with the item.
    public enum Action: Sendable, Equatable {
        /// Overwrite the existing item.
        case replace
        /// Leave both untouched and go on with the next item.
        case skip
        /// Copy under a free name ("a 2.txt").
        case keepBoth
        /// Cancel the whole operation.
        case stop
    }

    /// The action.
    public var action: Action
    /// Use the same action for all later conflicts of this operation.
    public var applyToAll: Bool

    /// Creates a decision.
    public init(_ action: Action, applyToAll: Bool = false) {
        self.action = action
        self.applyToAll = applyToAll
    }
}

/// An item failed with an error.
public struct ItemFailure: Sendable {
    /// The item.
    public var path: VFSPath
    /// What went wrong.
    public var error: VFSError

    /// Creates a failure.
    public init(path: VFSPath, error: VFSError) {
        self.path = path
        self.error = error
    }
}

/// The user's answer to an ``ItemFailure``.
public struct FailureDecision: Sendable, Equatable {
    /// What to do.
    public enum Action: Sendable, Equatable {
        /// Try the same item again.
        case retry
        /// Leave this item and go on.
        case skip
        /// Cancel the whole operation.
        case stop
    }

    /// The action.
    public var action: Action
    /// For `skip`: skip all later failures too, without asking.
    public var applyToAll: Bool

    /// Creates a decision.
    public init(_ action: Action, applyToAll: Bool = false) {
        self.action = action
        self.applyToAll = applyToAll
    }
}

/// Answers the questions the engine never answers itself (ADR 0005). The UI implements it with
/// dialogs; tests use a scripted one. The engine waits (suspends) until an answer arrives.
public protocol ConflictResolver: Sendable {
    /// Called when a destination exists and the policy is ``ConflictPolicy/ask``.
    func resolve(_ conflict: Conflict) async -> ConflictDecision
    /// Called when an item fails.
    func resolve(_ failure: ItemFailure) async -> FailureDecision
}

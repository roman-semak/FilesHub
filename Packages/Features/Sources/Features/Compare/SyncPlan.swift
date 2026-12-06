/// A dry-run list of sync steps, made by ``SyncPlanner``. Nothing has run yet: the user reviews
/// it, unchecks steps, and then ``SyncExecutor`` runs what is left.
public struct SyncPlan: Sendable {
    /// The mode it was planned for.
    public let mode: SyncMode
    /// The source side for one-way modes.
    public let direction: SyncDirection
    /// The steps, copies before deletions, each group in path order.
    public private(set) var actions: [SyncAction]
    /// Entries left alone, for the user to look at.
    public let conflicts: [SyncConflict]

    /// Creates a plan.
    public init(mode: SyncMode, direction: SyncDirection, actions: [SyncAction], conflicts: [SyncConflict]) {
        self.mode = mode
        self.direction = direction
        self.actions = actions
        self.conflicts = conflicts
    }

    /// Checks or unchecks the steps at `paths`.
    public mutating func setIncluded(_ isIncluded: Bool, for paths: some Sequence<RelativePath>) {
        let paths = Set(paths)
        for index in actions.indices where paths.contains(actions[index].path) {
            actions[index].isIncluded = isIncluded
        }
    }

    /// The steps that will run.
    public var includedActions: [SyncAction] {
        actions.filter(\.isIncluded)
    }

    /// `true` when a checked step deletes permanently, so the UI must ask first.
    public var hasPermanentDeletions: Bool {
        actions.contains { $0.isIncluded && $0.kind == .deletePermanently }
    }

    /// Totals of the checked steps.
    public var totals: Totals {
        var totals = Totals()
        for action in actions where action.isIncluded {
            switch action.kind {
            case .copy, .replace:
                totals.copies += 1
                totals.bytes += action.item.size ?? 0
            case .trash:
                totals.trash += 1
            case .deletePermanently:
                totals.permanentDeletions += 1
            }
        }
        return totals
    }

    /// Counts of the checked steps.
    public struct Totals: Sendable, Equatable {
        /// Copies and replacements.
        public var copies = 0
        /// Bytes of copied files (folders count as 0: their size is not known before the copy).
        public var bytes: Int64 = 0
        /// Entries going to the Trash.
        public var trash = 0
        /// Entries deleted permanently.
        public var permanentDeletions = 0
    }
}

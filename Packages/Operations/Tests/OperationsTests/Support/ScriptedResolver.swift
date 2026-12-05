import Operations

/// Answers conflicts and failures from scripted lists and records what it was asked.
/// When a list runs out, it answers "stop", so an unexpected question ends the test visibly.
actor ScriptedResolver: ConflictResolver {
    private var conflictAnswers: [ConflictDecision]
    private var failureAnswers: [FailureDecision]
    private(set) var conflicts: [Conflict] = []
    private(set) var failures: [ItemFailure] = []

    init(conflicts: [ConflictDecision] = [], failures: [FailureDecision] = []) {
        conflictAnswers = conflicts
        failureAnswers = failures
    }

    func resolve(_ conflict: Conflict) -> ConflictDecision {
        conflicts.append(conflict)
        return conflictAnswers.isEmpty ? ConflictDecision(.stop) : conflictAnswers.removeFirst()
    }

    func resolve(_ failure: ItemFailure) -> FailureDecision {
        failures.append(failure)
        return failureAnswers.isEmpty ? FailureDecision(.stop) : failureAnswers.removeFirst()
    }
}

# 0005. Operation engine: planned jobs on a queue, user decisions through a resolver

- Status: Proposed
- Date: 2026-12-05

## Context
M2 adds copy, move, rename, new folder, Trash and permanent delete, between any two providers.
CLAUDE.md makes data safety priority #1. No half-written files, Trash by default, and every
operation cancellable with progress. Overwrites happen only by policy. Destructive paths need
tests for cancellation and for errors mid-way.

## Decision
- Package `Operations` owns the engine. UI talks to it only through its public types.
- **Two phases per operation.**
  1. *Plan*: walk the sources with `list` and build a flat list of steps (make folder, copy file,
     remove source, …) with sizes. This gives exact totals for progress. It also catches a copy
     into itself before anything is written.
  2. *Execute*: run the steps in order.
- **Files are copied with `read` → `write` streams.** The writer is committed only after the last
  chunk, so an interrupted copy leaves nothing behind (the `.dpart` contract of ADR 0003). A
  same-provider copy uses the provider's native copy when it offers one (ADR 0006).
- **Move.** Within one provider it is `move` (an atomic rename). Across providers, or on
  `VFSError.crossDevice`, it is copy then delete. Each source file is deleted only after its copy
  has been committed. A failure mid-way never loses data, it only leaves a partial copy plus all
  of the source.
- **The engine never decides destructive questions itself.** On a conflict or an item error it
  suspends and asks a `ConflictResolver` (implemented by the UI), which answers:
  - for conflicts: `replace`, `skip`, `keepBoth`, `stop`, optionally *apply to all*;
  - for errors: `retry`, `skip`, `stop`.

  The `ConflictPolicy` set at the start can pre-answer conflicts. `ask` is the default in the UI.
- **Control and reporting.**
  - Pause and resume are cooperative: checked between steps and between chunks.
  - Cancel is Swift task cancellation, and the open writer is aborted.
  - Progress is reported as value snapshots (bytes, items, current item, speed) on an `AsyncStream`,
    throttled to ~10 per second.
- **Queue.** `OperationQueue` is an actor and runs up to 2 operations at a time. A `@MainActor`
  `OperationsCenter` in UI mirrors it for SwiftUI.
- **Trash vs permanent delete.**
  - Delete means Trash. When a provider can't trash (most remotes), the UI must get an explicit
    "delete permanently" confirmation.
  - Permanent delete always needs confirmation.
- **Undo** (rename, new folder, move, Trash, copy) records the inverse operation in the window's
  `UndoManager` and runs it through the same queue. Undo of copy moves the copies to the Trash; it
  never deletes them permanently.

## Consequences
- Large trees pay a planning walk before the first byte moves. That's acceptable: it's what makes
  progress, ETA and the copy-into-itself check reliable. Planning is cancellable and streams counts.
- Fault-injecting provider wrappers are needed in tests to cover errors mid-way. They live in
  `VFSTestSupport`.
- Resuming an interrupted copy across app launches is out of scope for M2. Within a run,
  `retry` restarts the failed file.

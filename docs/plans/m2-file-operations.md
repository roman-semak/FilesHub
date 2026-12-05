# M2 plan: file operations

Design: ADR 0005 (engine) and ADR 0006 (Trash and native copy in VFS). One commit per step,
tests in the same commit, and every step is pushed after `check` passes.

| # | Step | Package | Key tests |
|---|------|---------|-----------|
| 1 | `TrashingProvider`, `NativeCopyingProvider` and capability flags; contract cases; `InMemoryProvider` conformance; `FaultyProvider` wrapper (fail or hang on the Nth chunk or call) | VFS | contract: no partial copy on cancel or error, no overwrite without the flag |
| 2 | `LocalProvider.trash` (`trashItem`) and `copy` (`copyfile` with `COPYFILE_ALL\|CLONE` → `.dpart` → atomic rename, status callback for progress and cancel) | Providers | xattrs and permissions preserved, cancel mid-copy leaves nothing, temp dirs only |
| 3 | Operation model: `FileOperation`, `OperationProgress`, `OperationState`, `ConflictResolver`, `Resolution`; `keepBoth` naming ("a 2.txt", "a 3.txt") | Operations | naming edge cases (no extension, dotfiles, "a 2.txt" already taken) |
| 4 | Planner: walk sources into steps with sizes; copy-into-itself and same-path checks | Operations | trees, symlinks not followed, cancel during scan |
| 5 | Executor: copy, move (rename, or copy then delete per file), mkdir, rename, Trash, permanent delete; pause gate; conflicts and errors through the resolver | Operations | **cancel mid-way and error mid-way for copy, move and delete**; source intact after a failed cross-provider move; all conflict answers including *apply to all* |
| 6 | `OperationQueue` actor (2 at a time), progress stream (~10/s), pause, resume, cancel | Operations | ordering, concurrency limit, cancel a queued vs a running operation |
| 7 | Benchmark: copy 10k small files vs `FileManager.copyItem` and `ditto`, as a stand-in for Finder (Finder can't be scripted reliably) | Operations | opt-in `DUALPANE_BENCH=1`, budget ≤ 1.5× |
| 8 | UI: `OperationsCenter` (@MainActor mirror), toolbar progress and operations popover (pause, cancel), conflict sheet, error sheet, confirm sheets (permanent delete; F5/F6 destination with an editable path) | UI | view-model tests with a scripted resolver |
| 9 | Commands and keys: F5 copy, F6 move, ⇧F6 rename (inline in the name cell), F7 new folder, ⌥⌘N new file, F8 / ⌘⌫ Trash, ⇧F8 / ⌥⌘⌫ delete permanently, ⌘C / ⌘V / ⌥⌘V; menu items for all of them | UI | keymap, menu enablement, inline-rename commit and cancel |
| 10 | Undo and redo for rename, new folder, move, Trash (Put Back) and copy (copies go to the Trash) via the window's `UndoManager` | UI + Operations | undo and redo round trips |
| 11 | Drag and drop: between panes (internal pasteboard type: provider ID + paths) and with Finder (file URLs); copy or move by Finder's modifier rules | UI | pasteboard round trip, drop on a folder row vs the pane |

Then: tick M2 in ROADMAP. M1's remaining F-keys are done in step 9.

## Risks
- `copyfile` status callback: a C callback with a context pointer under Swift 6 strict concurrency.
  It gets the same `Unmanaged` pattern as the FSEvents watcher, with a comment.
- Inline rename in `NSTableView` while diffed updates arrive: editing must survive a reload of the
  row and be cancelled if the row disappears.
- Benchmark against Finder is only approximated (see step 7).
- Undo history is per window and in memory; it doesn't survive relaunch.

## Not in M2
Resume across launches, sync, F3/F4 built-in viewer and editor (M6), remote Trash.

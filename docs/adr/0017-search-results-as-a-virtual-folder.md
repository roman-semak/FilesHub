# 0017. Search results as a read-only virtual folder

- Status: Accepted (decided without a review round: the task ran unattended, so please check it)
- Date: 2026-12-06

## Context
Search (M5) shows hits in its own window. Users want to treat the hits like any folder: select,
copy (F5), move (F6), Trash (F8), view (F3), Quick Look, in a normal pane. A result set is flat and
comes from many folders, and it is a snapshot: files can change or vanish afterwards.

Two shapes were weighed for the "folder":

1. **Virtual paths** (`/0001/name.txt`) with a table from virtual path to `(provider, real path)`.
   Every consumer of a `FileItem` path (viewer, Quick Look, drag and drop, the clipboard, the
   operation engine) would have to translate first, and a missed place would act on the wrong path.
2. **Real paths inside a read-only overlay provider.** The overlay's root lists the hits with their
   real paths on the searched file system. Rows already are `(provider, real path)` pairs once the
   pane tells which provider the rows live on.

## Decision
Option 2.

- `SearchResultsProvider` (in `Features/Search`; `Core ← VFS ← Operations ← Features`) is a
  `Sendable` class wrapping the searched provider (`backing`) and the hits' `FileItem`s.
  - `list(/)` returns the hits in batches; items keep their real path, so `name` is the file name
    and `path.parent` is the real folder. Listing any other path is passed through to `backing`
    (a folder result can show its children).
  - `stat` and `read` pass through, so a vanished file reports `VFSError.notFound`.
  - Capabilities are only `randomAccess` (when `backing` has it). `write`, `move`, `delete` and
    `makeDirectory` throw `VFSError.unsupported`; `watch` returns `nil`.
  - The first listing is the snapshot as searched. Later listings `stat` each hit on `backing`
    (8 at a time), drop the ones that are gone for good, refresh size and date, and keep a hit if
    the check fails for another reason (a flaky connection must not empty the list).
  - It has its own `ProviderID`, so it never shares a pane identity with the real provider.
- `UI` adds `PaneViewModel.operationProvider`: `resultsProvider.backing` for a results pane, else
  `provider`. Everything that acts on *rows* uses it: F5/F6 sources, Trash, delete, rename,
  clipboard and drag ids, the viewer (F3 / ⇧F4), F4, archives opened from a result, and the
  "is it the local disk" checks. Everything that *creates things in the pane's folder* keeps using
  `provider` and is therefore refused: new folder, new file, paste, drop, batch rename.
  `PaneCommand.isSupported` got a `folder:` capability set for this (default: same as `active`).
- A results pane replaces the active tab (like an archive does), so the path bar shows
  `Search: <query>`. `onExitRoot` (Backspace) and `back` bring the previous folder back;
  opening a folder result or revealing a hit swaps in the real folder.
- No protocol change in `VFS` and no new dependency. The contract suite runs on it (the cases that
  need write access are skipped, as for the archive provider).

## Consequences
- Operations on results go through the normal engine with the real provider: native copy, clone,
  Trash and undo behave as in the original folder.
- Results are a snapshot. A reload drops hits that were deleted; hits that were added since the
  search don't appear (search again).
- A results pane is flat: no indentation or disclosure triangles (rows from different folders have
  no common root). Git status is off. Calculate Folder Sizes still works (it lists real folders
  through the pass-through).
- `SearchResultsProvider` passes `list` and `stat` of any path to `backing`. That is harmless
  (read-only, and the pane never asks), but it is not an access boundary.

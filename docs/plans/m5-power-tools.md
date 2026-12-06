# M5 Power tools — plan

The goal is the three power tools from the roadmap. All of them work on top of `FileSystemProvider`, so they apply to every provider, local and remote:
- folder compare and sync,
- batch rename,
- search.

The logic lives in `Packages/Features`, each tool in its own folder. The views live in `Packages/UI`. Every tool can be reached from the keyboard and from the menu.

Steps A–C are independent of each other and run in parallel (separate worktrees). Step D finishes off what M4 left open.

## Steps

| # | Step | Packages | Tests |
|---|---|---|---|
| A ✅ | **Folder compare and sync.** Recursive compare of two folders on any two providers, by size + date (with a tolerance for FAT/FTP/S3 rounding) or by content hash. Result tree: same / left-only / right-only / newer left / newer right / conflict. Sync: one-way (mirror, update) and two-way, planned as a dry-run list of actions that the user reviews, then run through the operation engine (copy and Trash, never a silent overwrite). | Features/Compare, UI | comparer on in-memory providers, tolerance, hash mode, planner per mode, deletions only in mirror mode, cancellation |
| B ✅ | **Batch rename.** Pattern tokens `[N]` name, `[E]` extension, `[C]` counter (start, step, digits), `[D]`/`[T]` date and time, `[P]` parent folder; find/replace (plain text or regex with capture groups), case changes, live preview. Collisions and invalid names are flagged before anything runs. The run goes through the operation engine; two-phase for swaps (a→b, b→a); undoable. | Features/BatchRename, UI | parser and tokens, regex, collision detection, swap chains, preview/apply equality, undo |
| C ✅ | **Search.** By name (glob, regex, substring) and content (text). Local: Spotlight (`NSMetadataQuery`) where the volume is indexed, else its own traversal. Remote: its own async traversal with limits (depth, file size for content) and cancellation. Results stream into a results panel; selecting a result reveals it in a pane. | Features/Search, UI | matcher units, traversal on in-memory provider, content search limits, cancellation, streaming order |
| D ✅ | **M4 follow-ups.** Google Drive reads pinned to a revision (`headRevisionId`); a duplicate-name badge in panes through a provider-neutral VFS hook (UI must not know `GoogleDriveProvider`). | VFS, Providers, UI | mixed-read test; badge shown for duplicates via the hook |

Step D notes:
- Google Drive reads ask for `headRevisionId` with the size and fetch every chunk from
  `files/{id}/revisions/{rev}?alt=media`, so a file replaced mid-read is not mixed. If that revision
  is pruned meanwhile, the read fails with "changed on Google Drive while it was being read"; if the
  file itself is gone, with `notFound`. Exports (Docs, Sheets…) are still read whole. Without a
  `headRevisionId` the current content is read as before.
- Duplicate-name badge through the new optional `AnnotatingProvider` protocol and `.annotations`
  capability in VFS (ADR 0014): the pane asks once a folder is loaded (and after later publishes),
  gets a dictionary of notes, and shows an `exclamationmark.triangle` badge with tooltip and VoiceOver
  label in the Name cell. Providers without the capability are never asked. `FileItem` and
  `FileSystemProvider` are unchanged; the contract suite too.
- Not checked against a real Google account: revision ranges and pruning timing are as documented
  by Google, verified only on the fake.

Step A notes:
- `Features/Compare`: `FolderComparer` lists both sides of each folder concurrently and recurses into folders present on both sides; one-sided folders are not walked (they are copied or deleted whole). Modes: size + date (tolerance, default 2 s), content (both files streamed side by side, chunk by chunk, stops at the first difference; a newer side is still reported when the bytes differ), name only. Hidden entries are off by default; exclude globs (`fnmatch`) match the name, or the relative path when the pattern has a `/`. Symlinks are never followed: two links are equal when their targets are. Comparing a folder with itself or a subfolder is refused. A subfolder that can't be listed becomes an `error` entry; only the roots failing ends the compare. Progress (folders, entries, bytes) is reported ~10×/s; the tree appears when the walk ends.
- Names are matched with Swift `String` equality, so NFC and NFD spellings of a name pair up. Case is significant: `A.txt` and `a.txt` on a case-sensitive server show as left-only + right-only.
- `SyncPlanner` (pure): update = new/newer on the source side; mirror = also replaces files that differ or are newer on the destination (flagged "Replace newer") and deletes destination extras (Trash, or `deletePermanently` when the provider has no Trash, which the UI confirms first); two-way = new/newer both ways, never deletes. Changed-on-both-sides (`differs`) is a conflict in update and two-way; type mismatches and errors are conflicts in every mode. Conflicts are listed, never acted on. Every step can be unchecked.
- `SyncExecutor` turns the checked steps into ordinary engine requests: copies grouped by direction + destination folder (new files with policy `skip`, so a file that appeared since the compare is never overwritten; replacements with `overwrite`), then one Trash/delete request per side. Copies run before deletions; a cancelled or failed batch ends the sync before any later batch. In the app the batches go through the window's `OperationsCenter`, so they appear in the operations list with progress/pause/cancel and use the usual conflict/error sheets. Sync is not added to Undo.
- UI: Commands ▸ Compare Folders… (⌃⌘C) opens a sheet for the two panes' folders: options bar (⌘R compare), result tree (`NSOutlineView`), "Show differences only" (⌘D), sync mode + direction, step list (`NSTableView`, Space toggles the selected steps), ⌘↩ Synchronize, Esc stops or closes. After a sync it compares again. There is no ⌘K palette yet (M6), so no palette entry.
- Not verified on screen: the sheet was built and unit-tested through `CompareModel`, but not looked at in the running app. The "Commands" menu is a separate `CompareCommands` so other tools can join or move it.

Step C notes:
- Code: `Packages/Features/Sources/Features/Search` (query, matchers, `LineScanner`, `TraversalSearchEngine`, `SearchService`, `Spotlight/`) and `Packages/UI/Sources/UI/Search` (model, form, sheet, AppKit results table, reveal). Features got its own string catalog (`Resources/Localizable.xcstrings`, en + uk).
- Engine choice: `SearchService` uses Spotlight only on the provider the app marks as the local disk (`SpotlightSearchEngine`, injected in `MainWindowView`), and only for substring/wildcard names and plain-text content without hidden files. Otherwise it falls back to the traversal and the window says why (`IndexFallbackReason`). The user can also turn Spotlight off per search.
- "Is the volume indexed" has no public API: the heuristic is a local volume with a `.Spotlight-V100` store (on the startup disk, under `/System/Volumes/Data`). Spotlight only narrows candidates; every candidate is re-checked by our own matchers and filters, and content candidates are read to confirm the match and get the preview line, so Spotlight can miss files but never adds wrong ones.
- Traversal: breadth-first, 4 listings + 4 reads at once on the local disk, 2 + 2 on servers; unreadable subfolders and files are skipped, only a root failure is an error; symlinks are not followed (no loops). Content matching is per line (like grep): binary files (NUL in the first 8 KB) are skipped; BOM selects UTF-8/UTF-16; lines that aren't UTF-8 fall back to Windows-1251; lines over 1 MB are matched in overlapping pieces. Default content size limit 50 MB.
- Keys: ⌘F (File ▸ Find Files…) and ⌥F7 (pane key map); Return in a field or ⌘Return searches; Return / double-click / ⌘R shows the result in the pane (it navigates to the folder and selects the item, turning on hidden files if needed); Esc stops a running search, then closes. There is no ⌘K palette yet (M6); `.search` is a `PaneCommand`, so the palette will pick it up.
- Skipped: "Feed to pane" (results as a virtual folder) needs a results provider; left for M6. Progress shows the hit count, not the folder being scanned.
- Tests: Spotlight is tested only for the decision logic and predicate building; real Spotlight results in a temp folder are indexed asynchronously (or not at all on CI), so such tests would be flaky.

Step B notes:
- **Engine.** New `OperationRequest.batchRename(BatchRename)`, one operation and one undo step. The planner checks all names first. An invalid name, or two items with the same target, fails the batch before anything is renamed. `RenameSequencer` orders the renames: chains run from their free end (Kahn's algorithm), and what is left are rings. Each ring is one `renameCycle` step: the first item moves to a hidden `.<name>.<id>.rename` in the same folder, the others move into the names freed behind them, then the parked item takes its target. If one move fails, the ring rolls back in reverse, so no temp name is left behind. Retry, Skip and Stop then apply to the whole ring, which counts as one item in progress. A taken name outside the batch is an item error (never an overwrite). Stop or cancel keeps finished renames, and they stay in the journal. Undo is the reverse batch, so swaps undo as swaps.
- **Name comparison.** Names are compared case- and normalization-insensitively everywhere (`BatchRename.collisionKey`). Case-only renames go through the existing temp-name rename. `a → B, b → A` is a ring. On case-sensitive servers this is stricter than needed (`x → A` next to `a` is flagged), which is accepted.
- **Patterns** (`Features/BatchRename`) follow Total Commander:
  - `[N]` and `[E]` take 1-based ranges: `[N2-5]`, `[N3]`, `[N2-]`, `[N-3-]`, `[N2,4]`, and `[N1--2]` for "up to the second-last character". Ranges outside the name are clamped.
  - `[C]` uses the sheet's start, step and digits. `[C:start:step:digits]` overrides them, and an empty field keeps the sheet's value.
  - `[D]` is `yyyy-MM-dd` and `[T]` is `HH.mm.ss` (no colon on macOS). Both use the modification date in en_US_POSIX.
  - `[P]` is the parent folder name, and `[[` is a literal `[`. Token letters may be lower case.
- **Rule order:** patterns, then find & replace, then the case change. Plain find text is escaped into an NSRegularExpression, so plain and regex share one path. Regex templates take `$1`. Matching ignores case by default. "Apply to" (name / extension / both) scopes find & replace and the case change. With "both", find & replace sees `name.ext` as one string. "Title Case" lower-cases the rest of each word.
- **Issues.** These block Rename: empty or whitespace-only name, `.`/`..`, forbidden characters, more than 255 UTF-8 bytes, a duplicate in the batch, a collision with an item that isn't renamed (hidden items included, because the sheet lists the folders itself). The forbidden characters are `/ : NUL` on the local disk and `/ NUL` elsewhere. "Unchanged" doesn't block. Rename is enabled only once the preview matches the rules on screen.
- **UI.**
  - Batch Rename… (⌃M, as in Total Commander, because ⌘M is Minimize) sits in the File menu and the pane keymap. It renames the selection when two or more rows are selected, otherwise every listed item: the cursor row always counts as selected.
  - The sheet has pattern fields with token menus, find/replace, case and scope pickers, and counter fields. The preview is an `NSTableView`, with blocked rows in red and VoiceOver row labels. It is computed off the main actor with an 80 ms debounce.
  - If a run stops or skips items, an alert lists what was renamed ("Renamed 2 of 5 items" + up to 10 names).
  - No ⌘K palette yet (M6). `PaneCommand.batchRename` is ready for it.
- Not verified by hand: the sheet's look and VoiceOver reading in the running app, and remote providers (covered only through the in-memory and local providers).

## Risks
- **Spotlight** returns results only for indexed volumes, and its results lag a little behind disk changes. When it is not available, search falls back to its own traversal and says so in the UI.
- **Two-way sync has no history in M5.** Without a stored snapshot, a "deleted on one side" can't be told from "new on the other". Two-way mode therefore never deletes; it only copies newer files and flags conflicts. Snapshot-based sync is a later milestone.
- **Rename on case-insensitive file systems.** APFS (default) and Dropbox treat `A.txt` and `a.txt` as the same name, so a case-only rename must not be reported as a collision.

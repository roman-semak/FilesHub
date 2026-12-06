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
| A | **Folder compare and sync.** Recursive compare of two folders on any two providers, by size + date (with a tolerance for FAT/FTP/S3 rounding) or by content hash. Result tree: same / left-only / right-only / newer left / newer right / conflict. Sync: one-way (mirror, update) and two-way, planned as a dry-run list of actions that the user reviews, then run through the operation engine (copy and Trash, never a silent overwrite). | Features/Compare, UI | comparer on in-memory providers, tolerance, hash mode, planner per mode, deletions only in mirror mode, cancellation |
| B ✅ | **Batch rename.** Pattern tokens `[N]` name, `[E]` extension, `[C]` counter (start, step, digits), `[D]`/`[T]` date and time, `[P]` parent folder; find/replace (plain text or regex with capture groups), case changes, live preview. Collisions and invalid names are flagged before anything runs. The run goes through the operation engine; two-phase for swaps (a→b, b→a); undoable. | Features/BatchRename, UI | parser and tokens, regex, collision detection, swap chains, preview/apply equality, undo |
| C | **Search.** By name (glob, regex, substring) and content (text). Local: Spotlight (`NSMetadataQuery`) where the volume is indexed, else its own traversal. Remote: its own async traversal with limits (depth, file size for content) and cancellation. Results stream into a results panel; selecting a result reveals it in a pane. | Features/Search, UI | matcher units, traversal on in-memory provider, content search limits, cancellation, streaming order |
| D | **M4 follow-ups.** Google Drive reads pinned to a revision (`headRevisionId`); a duplicate-name badge in panes through a provider-neutral VFS hook (UI must not know `GoogleDriveProvider`). | VFS, Providers, UI | mixed-read test; badge shown for duplicates via the hook |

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

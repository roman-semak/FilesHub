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
| B | **Batch rename.** Pattern tokens `[N]` name, `[E]` extension, `[C]` counter (start, step, digits), `[D]`/`[T]` date and time, `[P]` parent folder; find/replace (plain text or regex with capture groups), case changes, live preview. Collisions and invalid names are flagged before anything runs. The run goes through the operation engine; two-phase for swaps (a→b, b→a); undoable. | Features/BatchRename, UI | parser and tokens, regex, collision detection, swap chains, preview/apply equality, undo |
| C | **Search.** By name (glob, regex, substring) and content (text). Local: Spotlight (`NSMetadataQuery`) where the volume is indexed, else its own traversal. Remote: its own async traversal with limits (depth, file size for content) and cancellation. Results stream into a results panel; selecting a result reveals it in a pane. | Features/Search, UI | matcher units, traversal on in-memory provider, content search limits, cancellation, streaming order |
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

## Risks
- **Spotlight** returns results only for indexed volumes, and its results lag a little behind disk changes. When it is not available, search falls back to its own traversal and says so in the UI.
- **Two-way sync has no history in M5.** Without a stored snapshot, a "deleted on one side" can't be told from "new on the other". Two-way mode therefore never deletes; it only copies newer files and flags conflicts. Snapshot-based sync is a later milestone.
- **Rename on case-insensitive file systems.** APFS (default) and Dropbox treat `A.txt` and `a.txt` as the same name, so a case-only rename must not be reported as a collision.

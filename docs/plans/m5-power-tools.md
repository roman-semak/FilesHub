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
| C ✅ | **Search.** By name (glob, regex, substring) and content (text). Local: Spotlight (`NSMetadataQuery`) where the volume is indexed, else its own traversal. Remote: its own async traversal with limits (depth, file size for content) and cancellation. Results stream into a results panel; selecting a result reveals it in a pane. | Features/Search, UI | matcher units, traversal on in-memory provider, content search limits, cancellation, streaming order |
| D | **M4 follow-ups.** Google Drive reads pinned to a revision (`headRevisionId`); a duplicate-name badge in panes through a provider-neutral VFS hook (UI must not know `GoogleDriveProvider`). | VFS, Providers, UI | mixed-read test; badge shown for duplicates via the hook |

Step C notes:
- Code: `Packages/Features/Sources/Features/Search` (query, matchers, `LineScanner`, `TraversalSearchEngine`, `SearchService`, `Spotlight/`) and `Packages/UI/Sources/UI/Search` (model, form, sheet, AppKit results table, reveal). Features got its own string catalog (`Resources/Localizable.xcstrings`, en + uk).
- Engine choice: `SearchService` uses Spotlight only on the provider the app marks as the local disk (`SpotlightSearchEngine`, injected in `MainWindowView`), and only for substring/wildcard names and plain-text content without hidden files. Otherwise it falls back to the traversal and the window says why (`IndexFallbackReason`). The user can also turn Spotlight off per search.
- "Is the volume indexed" has no public API: the heuristic is a local volume with a `.Spotlight-V100` store (on the startup disk, under `/System/Volumes/Data`). Spotlight only narrows candidates; every candidate is re-checked by our own matchers and filters, and content candidates are read to confirm the match and get the preview line, so Spotlight can miss files but never adds wrong ones.
- Traversal: breadth-first, 4 listings + 4 reads at once on the local disk, 2 + 2 on servers; unreadable subfolders and files are skipped, only a root failure is an error; symlinks are not followed (no loops). Content matching is per line (like grep): binary files (NUL in the first 8 KB) are skipped; BOM selects UTF-8/UTF-16; lines that aren't UTF-8 fall back to Windows-1251; lines over 1 MB are matched in overlapping pieces. Default content size limit 50 MB.
- Keys: ⌘F (File ▸ Find Files…) and ⌥F7 (pane key map); Return in a field or ⌘Return searches; Return / double-click / ⌘R shows the result in the pane (it navigates to the folder and selects the item, turning on hidden files if needed); Esc stops a running search, then closes. There is no ⌘K palette yet (M6); `.search` is a `PaneCommand`, so the palette will pick it up.
- Skipped: "Feed to pane" (results as a virtual folder) needs a results provider; left for M6. Progress shows the hit count, not the folder being scanned.
- Tests: Spotlight is tested only for the decision logic and predicate building; real Spotlight results in a temp folder are indexed asynchronously (or not at all on CI), so such tests would be flaky.

## Risks
- **Spotlight** returns results only for indexed volumes, and its results lag a little behind disk changes. When it is not available, search falls back to its own traversal and says so in the UI.
- **Two-way sync has no history in M5.** Without a stored snapshot, a "deleted on one side" can't be told from "new on the other". Two-way mode therefore never deletes; it only copies newer files and flags conflicts. Snapshot-based sync is a later milestone.
- **Rename on case-insensitive file systems.** APFS (default) and Dropbox treat `A.txt` and `a.txt` as the same name, so a case-only rename must not be reported as a collision.

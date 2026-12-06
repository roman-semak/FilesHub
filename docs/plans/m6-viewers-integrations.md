# M6 Viewers & integrations: plan

The goal is the M6 roadmap items. All five steps are independent. Each one is built in its own worktree by a separate agent and merged one by one.

## Steps

| # | Step | Packages | Tests |
|---|---|---|---|
| A ✅ | **Archives as folders.** `ArchiveProvider` (zip, tar, tar.gz/bz2/xz, 7z read where libarchive supports it). Entering an archive in a pane browses it like a folder, read-only. A "Create Archive…" command (zip, tar.gz) runs as a queued operation: `.dpart` + rename, cancellable. libarchive comes through the system library (wrapper), no new package dependency. ADR. | Providers/Archive, Operations/Features, UI | contract suite (read-only cases) on fixture archives; nested folders; unicode names; create → list round trip; cancel mid-create leaves nothing |
| B ✅ | **Built-in viewer (F3) and text editor (F4 option).** The viewer handles text (encoding detection, huge files paged, not loaded whole), hex and images. The editor has syntax highlighting (own lightweight highlighter for common languages, no dependency), find/replace, and saving through the provider (atomic write, conflict if the file changed underneath). Works for remote files through VFS. | Features/Viewer, UI | encoding detection, paging of large files, highlighter tokens, save conflict, remote via in-memory provider |
| C ✅ | **Open terminal here, and a Git status column.** "Open in Terminal" (Terminal, iTerm, Ghostty, the user picks in settings) for local folders. Git status column in panes for local repos (`git status --porcelain=v2 -z` via `Process`, debounced, off the main actor), with a branch shown in the path bar. | Features/Git, UI, App | porcelain parser, repo detection, debounce/cancel, terminal command building |
| D ✅ | **⌘K command palette and Quick Open.** One command registry that every menu and pane command reports into. The palette has fuzzy search, shortcuts shown, and recently used items first. Quick Open (⌘P) uses a fuzzy file finder in the current folder tree (bounded traversal, reusing Search). | UI (+ Features/Search reuse) | fuzzy scorer, registry covers all commands, recents, Quick Open traversal limits |
| E ✅ | **App uninstaller.** Pick an `.app`, then find its leftovers in `~/Library` (Application Support, Caches, Preferences, Containers, Group Containers, Saved Application State, Logs, HTTPStorages, WebKit, LaunchAgents) by bundle id and name. The list can be reviewed and unchecked. Everything goes to the Trash (never a permanent delete). System and Apple apps are refused. | Features/Uninstaller, UI | matcher on a fake home dir in temp, refusal rules, Trash-only, cancellation |

Step E notes:
- Code: `Packages/Features/Sources/Features/Uninstaller` (`AppBundleInfo`, `UninstallRefusal`, `LeftoverLocation`, `LeftoverMatcher`, `LeftoverScanner`, `UninstallPlan`, `UninstallExecutor`) and `Packages/UI/Sources/UI/Uninstaller` (environment, model, sheet, window extension). New `PaneCommand.uninstallApp` (window command, so the palette can list it) and File ▸ Uninstall App… (no shortcut). It uses the `.app` under the cursor of a local pane; otherwise an open panel in `/Applications`.
- `AppBundleInfo` reads `Contents/Info.plist`; the team id comes from `SecStaticCodeCreateWithPath` + `SecCodeCopySigningInformation` (read-only, no `codesign` process, validity not checked: it only finds group containers).
- Locations: `~/Library` Application Support, Caches, Preferences, Preferences/ByHost, Containers, Group Containers, Saved Application State, Logs, HTTPStorages, WebKit, Cookies, LaunchAgents, Application Scripts; `/Library` Application Support, Caches, Preferences, Logs, LaunchAgents, LaunchDaemons, PrivilegedHelperTools are listed as "Needs admin — not removed" and can't be checked (and `UninstallPlan` drops them even if they were). Only direct children of those folders are considered.
- Matching (case-insensitive): exact = bundle id with no or a known ending (`.plist`, `.savedState`, `.binarycookies`, `.log`, `.sfl*`, ByHost `.<host>.plist`), `<team>.<bundle id>` / `group.<bundle id>` group containers, and `launchd` plists whose `Label` is the id (or below it) or whose `Program`/`ProgramArguments[0]` is inside the app. Related (checked) = `<bundle id>.<more>` (helpers, extensions). Probable (unchecked) = other group containers of the same team (often shared by a vendor's apps), and the app's display/bundle/file name as a whole word (no letter or digit next to it, so “Notes” never matches `NotesPlus`). Names that look like another bundle id (3+ dot parts, no spaces) are never probable. Names under 3 characters are not used.
- Refusals, in this order: apps under `/System`, `com.apple.*`, DualPane itself (bundle id or bundle URL), running apps. Decision: a running app is refused with an alert that offers "Quit “X”" (`NSRunningApplication.terminate()`, a polite quit); the user then starts again. Refusals are re-checked right before the Trash runs, in case the app was launched while the sheet was open.
- Execution: one `.trash` request through the window's `OperationHistory` (queue, progress, pause/cancel, error sheet with retry/skip/stop) and so one Undo step (the engine's Trash undo moves items back). `UninstallPlan` re-validates every item (app bundle, or a direct child of a user location) and drops nested duplicates; a provider without Trash is refused (`trashUnavailable`), never deleted. Skipped/cancelled items and the system items left alone are listed in an alert afterwards.
- Scan and sizes run off the main actor (`LeftoverScanner` is a `Sendable` struct; sizes use allocated sizes, symlinks not followed). The scan reads the disk with `FileManager`, not through VFS: it is about this Mac's own `Library`; removal still goes through the engine.
- Tests: fake home + fake `/Library` + fake `Applications` in the temp dir (`FakeHome`); execution runs on `InMemoryProvider`/`FaultyProvider` mirroring those paths, so no test moves anything on disk. Not verified on screen, and never run against the real `~/Library`.

Step D notes:
- **Registry.** `CommandRegistry.descriptors(for:)` (`Packages/UI/Sources/UI/Palette/`) builds the palette from
  `PaneCommand.allCases` + `WindowCommand.allCases` + the sidebar favorites ("Go to …"). Nothing is listed by hand.
  `PaneCommand.info` and `WindowCommand.info` are exhaustive switches (title, SF Symbol, category, menu shortcut,
  `CommandRequirement`), so a new case doesn't compile until it is described there.
- **Enabled state.** `DualPaneViewModel.isAvailable(_:)` = the requirement (cursor, targets, rows, tabs, history,
  no dialog up) + the existing capability check `canPerform(_:from:)`. Disabled commands are listed dimmed, sorted
  after enabled ones, and can't be run.
- **Menus.** The menus in `DualPaneCommands` were not rewritten (other steps edit them in parallel). Titles in
  `info` use the same localization keys as the menu items, and a test checks that every shortcut the palette shows is
  the one `PaneKeymap` actually binds (⌘F for Find is the only menu-only one). Moving the menus onto `info` is a
  follow-up once the M6 branches are merged.
- **Fuzzy scorer.** `FuzzyMatcher`: subsequence match, folded per character (case + diacritics), best placement by
  dynamic programming with bonuses for word starts / camelCase humps / consecutive runs / prefix and gap penalties;
  `FuzzyMatch.ranges` drive the highlighting. Whitespace in the query is ignored.
- **Palette UI.** ⌘K (View menu) and ⇧⌘P (invisible button in the window) show a sheet; the search field is an
  AppKit `NSTextField` so ↑/↓/Page Up/Down/Return/⌘Return/Esc are caught in `doCommandBy`. Recently used ids (20,
  `commandPalette.recents` in `UserDefaults`) come first. The chosen command runs in the sheet's `onDismiss`, so a
  command that opens a dialog isn't lost to the closing sheet. VoiceOver: rows have spoken labels (shortcut spelled
  out, "unavailable"), and moving the highlight posts an announcement.
- **Quick Open.** ⌘P (File menu, replacing Print). `QuickOpenLoader` reuses `TraversalSearchEngine` with an empty
  query (breadth-first, hidden files as in the pane, `node_modules` skipped) and stops at the limit: local 20 000
  items / 12 levels, servers 3 000 / 5 levels / 2 listings at a time. Ranking runs `@concurrent` off the main actor
  and is cancelled per keystroke; a match inside the file name counts double. Return reveals (folder: enter it;
  file: select it), ⌘Return also opens the file. Results are capped at 200 rows (a `LazyVStack`, not a file pane).
- **How to add a command to the palette.** A pane-level action: add a `PaneCommand` case — the compiler then points
  at `PaneCommand.info` (title, symbol, category, shortcut, requirement), and the case shows up in the palette.
  Anything else (a sheet, a window-wide action): add a `WindowCommand` case and fill in `info`,
  `canPerform(_:)` and `perform(_:)` in `WindowCommand.swift`. A command that lives only in its own `Commands`
  struct (like Compare Folders before this step) is invisible to the palette until it gets a case.
- Not verified by hand: the sheet's look, focus and key handling in the running app, and VoiceOver output
  (covered only by model tests).

Step C notes:
- **Open in Terminal** (⌃⌥T, File menu, `PaneCommand.openInTerminal`): opens the active pane's folder (not the cursor row: the cursor always counts as selected, so it would win almost every time). Terminal, iTerm2, Ghostty and Warp, found by bundle id; the folder is handed to the app with `NSWorkspace.open(_:withApplicationAt:)`, so no shell command is built. Falls back to Terminal (then any installed one) if the chosen app is gone. Disabled unless the pane shows the local disk (`fileURLProvider`, as Batch Rename does). The choice is a new Settings window (⌘,), `UserDefaults` key `terminalApp`.
- **Git** (`Features/Git`): `GitRepository.discover` walks up for `.git` (a folder needs `HEAD`; a file means worktree/submodule). `GitToolLocator` never runs the `/usr/bin/git` shim: it uses the Command Line Tools' git, else `xcode-select -p`'s, else Homebrew's; none → feature off, logged once. `GitStatusReader` runs `git -C <root> --no-optional-locks status --porcelain=v2 -z --branch --untracked-files=normal --ignored=no` through `ProcessRunner` (async, drains the pipe, terminates on cancel or 10 s timeout). A repository that times out is skipped for the rest of the session.
- **Pane**: `PaneViewModel.gitStatusSource` (set by the app for local panes only, copied to tabs and back-to-local panes). Status is read after a folder is listed, on reload, and 400 ms after file events (cancelling the previous run). The Git column is hidden outside repositories; only visible rows' Git cells are reloaded on a change. Folders roll up to "modified" ("conflicted" wins). Branch and ↑ahead ↓behind are in the pane's status bar.
- Not done: changes made outside the listed folder (a commit in a terminal, edits in subfolders) show after the next reload (⌘R) or folder change, since only the folder itself is watched.

Step B notes:
- Keys: **F3** opens the viewer, **F4** still opens the default app (or a remote-edit session), and **⇧F4** opens the built-in editor ("Edit in DualPane" in the File menu). Both new commands are ordinary `PaneCommand`s (`.view`, `.editBuiltIn`), so the palette can list them. A setting "Edit with: built-in / default app" was not added; two keys cover both without a preference.
- `Features/Viewer`: `EncodingDetector` (BOM → UTF-16 by zero-byte pattern → strict UTF-8 → Windows-1251 if high bytes cluster like Cyrillic words, else Windows-1252), `LineEnding`, `ContentSniffer` (image signatures, binary = NUL/control bytes), `PagedFileReader` (actor, ranged reads in 1 MB pages, 4-page LRU, stream-and-skip fallback without `randomAccess`), `TextWindowDecoder` (windows join exactly: no broken characters, optional whole-line edges), `HexFormatter`, `TextDocumentLoader` / `TextDocumentSaver`, `SyntaxHighlighter` + `SyntaxRules` + `HighlightPlanner`, `LineLocator`.
- Files up to 16 MB load whole (editable); larger ones are paged read-only (1 MB text windows, 256 KB hex windows, ⌥⌘↓/⌥⌘↑ and ⌘L "go to position" by percent). Find in a paged file searches the current window only. Images up to 256 MB show as images.
- Saving: the document's size and modification date are compared with the loaded stamp first; a difference (or a deleted file) asks Overwrite / Reload / Cancel. The write goes through `writeAll` (`.dpart` + rename / completed upload) with `overwrite` only after that check. Encoding, BOM and line endings are kept; characters the encoding can't hold refuse the save. Unsaved changes are asked about on close and on quit (`ViewerCenter.reviewUnsavedEditors()` in `AppDelegate`).
- Highlighting uses layout-manager temporary attributes (TextKit 1, non-contiguous layout) with dynamic system colours; edits re-colour only the planned range, the initial pass runs off the main actor (`@concurrent`). No colouring above 4 M UTF-16 units.
- Viewer keys: Esc/F3 close, ⌘F/⌥⌘F find/replace, ⌘G/⇧⌘G, ⌘E, ⌘L, ⌘S, ⌘1–3 modes, ⌥Z wrap; T/H/I/W in the read-only viewer. They're handled by the window before the main menu (⌘F is "Find Files…" there).
- Not verified by hand: the windows were not driven interactively (no UI automation); tests cover the models, colouring and save paths.

Step A notes:
- libarchive 3.7.4 from `/usr/lib/libarchive.2.dylib`. The SDK has `libarchive.tbd` but no
  headers, so `Providers/Sources/CArchive` holds a module map and a `shim.h` that declares only
  the functions we call (ADR 0015).
- `ArchiveProvider` is read-only, with only `randomAccess`. It indexes entries once when opened and
  adds folders the archive doesn't list. Reads decompress sequentially and skip up to a range.
  Files up to 1 MiB are cached. A single `.gz`/`.bz2`/`.xz` opens as one file.
- Unsafe entries (`../`, absolute, drive letters) are dropped and logged. Names without a charset
  fall back to CP866 for Cyrillic system languages, otherwise CP437. Encrypted entries are listed,
  but reading them gives a clear error.
- Archives on servers, or inside other archives, are downloaded to a temp file first. The download
  can be cancelled, and the temp file is deleted when the provider goes away.
- The seam is `ArchiveService` in VFS, because UI and Operations can't import Providers. The app
  injects `LibArchiveService`.
- Create Archive (⌥F5, File menu) is `OperationRequest.createArchive`, one queued step. The encoder
  produces bytes in memory and they are written through the destination's `FileWriter` (`.dpart` +
  rename locally, an atomic upload remotely). This replaces the planned "build in temp, then copy".
  Cancel, or an error answered with Skip/Stop, aborts the writer, so nothing is left behind. An
  existing archive is a normal conflict. A file whose size changes while it is packed fails the
  archive.
- Return or a double-click opens files with archive extensions. ⌃PageDown ("Open as Archive", Go
  menu) tries any file. The path bar shows `📦 archive.zip › inner`. Going up from the root
  returns to the folder, with the cursor on the archive.
- Known limits: no passwords. Files opened from inside an archive use the remote-edit copy, and
  saving them back fails (the archive is read-only). Zip/tar names may come back from libarchive
  in NFD.

## Risks
- **libarchive in the SDK.** The SDK has no public headers for it, so a small module map with only the declarations we use is needed, as was done for libcurl (ADR 0008).
- **Uninstaller false positives.** Leftovers are matched by name, which can catch another app's files. Only exact bundle id or a whole-word app-name match is used. Everything is checked by the user first and goes to the Trash.
- **Git is not always installed.** `/usr/bin/git` is a shim that needs the Command Line Tools. Without them, the Git column stays hidden and nothing prompts the user.
- **Shared files.** All agents touch `PaneCommand`, `DualPaneCommands`, `DualPaneView`, `DualPaneViewModel` and the string catalogs. These conflicts are resolved at merge by keeping both sides.

# M6 Viewers & integrations: plan

The goal is the M6 roadmap items. All five steps are independent. Each one is built in its own worktree by a separate agent and merged one by one.

## Steps

| # | Step | Packages | Tests |
|---|---|---|---|
| A | **Archives as folders.** `ArchiveProvider` (zip, tar, tar.gz/bz2/xz, 7z read where libarchive supports it). Entering an archive in a pane browses it like a folder, read-only. A "Create Archive…" command (zip, tar.gz) runs as a queued operation: `.dpart` + rename, cancellable. libarchive comes through the system library (wrapper), no new package dependency. ADR. | Providers/Archive, Operations/Features, UI | contract suite (read-only cases) on fixture archives; nested folders; unicode names; create → list round trip; cancel mid-create leaves nothing |
| B | **Built-in viewer (F3) and text editor (F4 option).** The viewer handles text (encoding detection, huge files paged, not loaded whole), hex and images. The editor has syntax highlighting (own lightweight highlighter for common languages, no dependency), find/replace, and saving through the provider (atomic write, conflict if the file changed underneath). Works for remote files through VFS. | Features/Viewer, UI | encoding detection, paging of large files, highlighter tokens, save conflict, remote via in-memory provider |
| C | **Open terminal here, and a Git status column.** "Open in Terminal" (Terminal, iTerm, Ghostty, the user picks in settings) for local folders. Git status column in panes for local repos (`git status --porcelain=v2 -z` via `Process`, debounced, off the main actor), with a branch shown in the path bar. | Features/Git, UI, App | porcelain parser, repo detection, debounce/cancel, terminal command building |
| D ✅ | **⌘K command palette and Quick Open.** One command registry that every menu and pane command reports into. The palette has fuzzy search, shortcuts shown, and recently used items first. Quick Open (⌘P) uses a fuzzy file finder in the current folder tree (bounded traversal, reusing Search). | UI (+ Features/Search reuse) | fuzzy scorer, registry covers all commands, recents, Quick Open traversal limits |
| E | **App uninstaller.** Pick an `.app`, then find its leftovers in `~/Library` (Application Support, Caches, Preferences, Containers, Group Containers, Saved Application State, Logs, HTTPStorages, WebKit, LaunchAgents) by bundle id and name. The list can be reviewed and unchecked. Everything goes to the Trash (never a permanent delete). System and Apple apps are refused. | Features/Uninstaller, UI | matcher on a fake home dir in temp, refusal rules, Trash-only, cancellation |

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

## Risks
- **libarchive in the SDK.** The SDK has no public headers for it, so a small module map with only the declarations we use is needed, as was done for libcurl (ADR 0008).
- **Uninstaller false positives.** Leftovers are matched by name, which can catch another app's files. Only exact bundle id or a whole-word app-name match is used. Everything is checked by the user first and goes to the Trash.
- **Git is not always installed.** `/usr/bin/git` is a shim that needs the Command Line Tools. Without them, the Git column stays hidden and nothing prompts the user.
- **Shared files.** All agents touch `PaneCommand`, `DualPaneCommands`, `DualPaneView`, `DualPaneViewModel` and the string catalogs. These conflicts are resolved at merge by keeping both sides.

# M6 Viewers & integrations: plan

The goal is the M6 roadmap items. All five steps are independent. Each one is built in its own worktree by a separate agent and merged one by one.

## Steps

| # | Step | Packages | Tests |
|---|---|---|---|
| A ✅ | **Archives as folders.** `ArchiveProvider` (zip, tar, tar.gz/bz2/xz, 7z read where libarchive supports it). Entering an archive in a pane browses it like a folder, read-only. A "Create Archive…" command (zip, tar.gz) runs as a queued operation: `.dpart` + rename, cancellable. libarchive comes through the system library (wrapper), no new package dependency. ADR. | Providers/Archive, Operations/Features, UI | contract suite (read-only cases) on fixture archives; nested folders; unicode names; create → list round trip; cancel mid-create leaves nothing |
| B | **Built-in viewer (F3) and text editor (F4 option).** The viewer handles text (encoding detection, huge files paged, not loaded whole), hex and images. The editor has syntax highlighting (own lightweight highlighter for common languages, no dependency), find/replace, and saving through the provider (atomic write, conflict if the file changed underneath). Works for remote files through VFS. | Features/Viewer, UI | encoding detection, paging of large files, highlighter tokens, save conflict, remote via in-memory provider |
| C | **Open terminal here, and a Git status column.** "Open in Terminal" (Terminal, iTerm, Ghostty, the user picks in settings) for local folders. Git status column in panes for local repos (`git status --porcelain=v2 -z` via `Process`, debounced, off the main actor), with a branch shown in the path bar. | Features/Git, UI, App | porcelain parser, repo detection, debounce/cancel, terminal command building |
| D | **⌘K command palette and Quick Open.** One command registry that every menu and pane command reports into. The palette has fuzzy search, shortcuts shown, and recently used items first. Quick Open (⌘P) uses a fuzzy file finder in the current folder tree (bounded traversal, reusing Search). | UI (+ Features/Search reuse) | fuzzy scorer, registry covers all commands, recents, Quick Open traversal limits |
| E | **App uninstaller.** Pick an `.app`, then find its leftovers in `~/Library` (Application Support, Caches, Preferences, Containers, Group Containers, Saved Application State, Logs, HTTPStorages, WebKit, LaunchAgents) by bundle id and name. The list can be reviewed and unchecked. Everything goes to the Trash (never a permanent delete). System and Apple apps are refused. | Features/Uninstaller, UI | matcher on a fake home dir in temp, refusal rules, Trash-only, cancellation |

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

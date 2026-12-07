# CLAUDE.md

Instructions for Claude Code working in this repository. Read fully before any task.

## Project

**DualPane** (working name) — a native macOS dual-pane file manager in the spirit of ForkLift 4,
Total Commander, Marta and Nimble Commander. Keyboard-first, fast on huge folders, with local,
remote (SFTP/FTP/SMB/WebDAV) and cloud (S3, Google Drive, Dropbox) file systems behind one
abstraction.

- Target: macOS 14+ (releases are Apple Silicon only; no Intel builds)
- Distribution: ad-hoc signed builds on GitHub Releases (no Apple Developer account: no Developer ID,
  notarization, Sparkle or File Provider; ADR 0002 amendment). Free / open source. **Not** Mac App Store, **no App Sandbox**
  (a file manager needs Full Disk Access).
- Owner: Roman — senior frontend engineer (Angular/React), newer to Swift. When you introduce a
  non-obvious Swift/AppKit pattern, add a 1–2 line comment explaining *why*, and mention it in your
  summary.

## Tech stack

- Swift 6, strict concurrency checking ON (`-strict-concurrency=complete`)
- UI: SwiftUI for app shell (window, sidebar, settings, sheets, palette);
  **AppKit `NSTableView` / `NSOutlineView`** for file panes (wrapped via `NSViewRepresentable`).
  Never use SwiftUI `List`/`Table` for file listings — it does not scale to 100k rows.
- Project generation: **XcodeGen** (`project.yml`). Never hand-edit `*.xcodeproj` — edit
  `project.yml` and regenerate.
- Logic lives in local Swift packages under `Packages/`, the app target is a thin shell.
- Dependencies (add new ones only after asking):
  - `swift-nio-ssh` / Citadel — SFTP
  - Soto (S3) — S3, B2, R2, MinIO
  - libarchive (via wrapper) — archives
  - GRDB — local persistence (bookmarks, connections, history)
  - Sparkle — updates
  - KeyboardShortcuts — user-configurable hotkeys
- Secrets: Keychain only. Never write passwords, keys or tokens to disk, logs, UserDefaults or GRDB.

## Repository layout

```
App/                      # app target: entry point, windows, menus, DI wiring
Packages/
  Core/                   # models (FileItem, FileURL/VFSPath), errors, utilities
  VFS/                    # FileSystemProvider protocol + contract test suite
  Connections/            # saved servers, Keychain secrets, ssh config, auth prompts (ADR 0009)
  Providers/              # Local, SFTP, FTP, SMB, WebDAV, S3, GDrive, Dropbox, Archive
  Operations/             # operation engine: queue, copy/move/delete/sync, conflicts
  Features/               # RemoteEdit, BatchRename, FolderCompare, Search, Preview, Git status
  UI/                     # pane views, table controllers, sidebar, palette, theming
  Mount/                  # local WebDAV server + NetFS mount for "Mount in Finder" (ADR 0017)
Tests/Integration/        # local sshd + pyftpdlib provider tests (servers.sh)
docs/                     # ADRs (docs/adr/NNNN-title.md), ROADMAP.md
project.yml
```

Dependency direction: `Core ← VFS ← Providers`, `Core ← Connections ← Providers/UI`, `VFS ← Operations ← Features ← UI ← App`, `VFS ← Mount ← UI`.
Lower layers must never import higher ones. `UI` never talks to a concrete provider.

## Commands

```bash
xcodegen generate                                   # after any project.yml change
xcodebuild -scheme DualPane -destination 'platform=macOS' build
xcodebuild -scheme DualPane -destination 'platform=macOS' test
swift test --package-path Packages/VFS              # fast package-level tests
swift test --package-path Packages/Operations
Tests/Integration/servers.sh start                  # local sshd + FTP/FTPS for integration tests
swiftformat . && swiftlint --strict
```

Before saying a task is done: build passes, relevant tests pass, `swiftlint --strict` is clean.
If you could not run something, say so explicitly.

## Core architecture rules

### VFS
All file access goes through `FileSystemProvider`:

```swift
protocol FileSystemProvider: Sendable {
    var id: ProviderID { get }
    var capabilities: ProviderCapabilities { get }   // canRename, canWatch, supportsRandomAccess…
    func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error>  // batched, streaming
    func stat(_ path: VFSPath) async throws -> FileItem
    func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error>
    func write(_ path: VFSPath, options: WriteOptions) async throws -> FileWriter
    func move(_ from: VFSPath, to: VFSPath) async throws
    func delete(_ path: VFSPath, recursive: Bool) async throws
    func makeDirectory(_ path: VFSPath) async throws
    func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>?
}
```

- Every provider must pass the shared contract suite in `Packages/VFS/Tests/Contract`.
  A new provider = implement + register in contract tests. No exceptions.
- Cross-provider copy = `read` stream → `write` stream. Do not special-case pairs unless an
  optimization is measured (e.g. server-side S3 copy, `clonefile` on APFS) — then add it behind
  a capability flag.
- Archives are providers too (browse zip like a folder).
- Model provider quirks explicitly: S3 has no real folders; Google Drive allows duplicate names;
  FTP listing formats vary. Don't paper over them silently.

### Operations — data safety is priority #1
- Never leave a half-written destination file: write to `.<name>.dpart` temp, then atomic rename.
- Local copies use `copyfile()` with `COPYFILE_ALL` (xattrs, ACLs, resource forks); prefer
  `clonefile` on same APFS volume.
- Delete means Trash by default (`FileManager.trashItem`). Permanent delete only by explicit
  user action with confirmation.
- Every operation is cancellable, reports progress, and is resumable where the provider allows.
- Conflicts surface to the UI via the conflict resolver; never overwrite without a policy.
- Destructive code paths require tests that cover cancellation mid-way and error mid-way.
- Never run destructive operations against real user folders in tests — use temp dirs only.

### Concurrency
- Providers and the operation engine are `actor`s or `Sendable` structs. UI state is `@MainActor`.
- No `DispatchQueue` in new code unless wrapping a C/ObjC API; no `Task.detached` without a comment.
- No blocking I/O on the main actor — ever. Directory listing is always async and batched.

### UI / UX
- Keyboard-first: every action reachable from keyboard and from the ⌘K command palette.
  Default keymap follows Total Commander (F3 view, F4 edit, F5 copy, F6 move, F7 mkdir, F8 delete,
  Tab switch pane) with mac-standard alternatives (⌘C/⌘V, ⌘⌫, Space = Quick Look).
- Panes must stay responsive with 100k items: diffed updates (`NSTableView` insert/remove/reload
  for changed rows), never `reloadData()` on every FSEvents tick — debounce.
- Follow macOS HIG; support light/dark, Dynamic Type where possible, VoiceOver labels on controls.
- All user-visible strings go through `String(localized:)`; locales: en, uk.

## Coding conventions
- No force unwraps / `try!` outside tests.
- Errors: typed `enum` per module conforming to `LocalizedError`; preserve underlying error.
- Logging: `os.Logger` with subsystem `app.dualpane` and per-module category. Never log file
  contents, credentials or full remote URLs with userinfo.
- Small files; one type per file for anything non-trivial.
- Public API of each package documented with `///`.
- Prefer value types; protocols at module boundaries; constructor injection (no singletons
  except `Logger`).

## How to work in this repo
1. For any task bigger than a small fix: first post a short plan (files to touch, approach,
   risks) and wait for approval.
2. Work in small, reviewable steps; one logical change per commit. Conventional Commits
   (`feat(vfs): …`, `fix(ops): …`).
3. Write or update tests in the same change. For bugs: failing test first.
4. Architectural decisions (new dependency, new module, changed protocol) → add an ADR in
   `docs/adr/` and ask before proceeding.
5. Do not add dependencies, change the minimum macOS version, enable sandboxing, or touch
   signing/notarization config without asking.
6. When a ROADMAP item is finished, tick it in `docs/ROADMAP.md`.
7. If something in this file conflicts with the task, stop and ask rather than guessing.

## Roadmap (summary — details in docs/ROADMAP.md)

- [x] **M0 Foundation** — XcodeGen, packages skeleton, CI (build+test+lint), ad-hoc release build, GitHub update check
- [x] **M1 Local dual-pane MVP** — virtualized panes, columns/sorting, keyboard nav, history, tabs, sidebar, path bar, FSEvents live refresh, Quick Look, hidden files
- [x] **M2 File operations** — copy/move/delete/rename/mkdir, operation queue (progress/pause/cancel), conflict dialog, drag & drop (incl. Finder), undo for basic ops
- [x] **M3 Remote I** — SFTP (password, keys, ssh config), FTP/FTPS, connection manager + Keychain, edit-remote-file-locally with auto upload
- [x] **M4 Remote II** — S3-compatible, WebDAV, SMB, Google Drive & Dropbox (OAuth); real-account checks pending
- [x] **M5 Power tools** — folder compare & sync (dry-run preview), batch rename (patterns, counters, regex, preview), search by name/content
- [x] **M6 Viewers & integrations** — archives as folders + create archive, built-in viewer/text editor, open in terminal, Git status column, ⌘K palette, Quick Open, app uninstaller
- [x] **M7 Extensibility & polish** — plugin system (JavaScriptCore), themes, keymap editor, mount remote as disk (local WebDAV + mount_webdav), onboarding, en/uk localization; licensing dropped (free/open source); real-mount checks pending

## Performance budgets (benchmarks in CI)
- Open local folder with 100k entries: first rows visible < 300 ms, full list < 2 s
- Scrolling: 60 fps on 100k rows
- Copy 10k small local files: within 1.5× of Finder
- Idle CPU ≈ 0%, idle memory < 150 MB with 4 tabs open

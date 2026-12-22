# Roadmap

Estimates assume full-time work by one developer. For evenings-only work, multiply by about 2.5–3.
A useful MVP (M1–M3) is about 3 months away. A version comparable to ForkLift is 6–8 months away.

## M0 Foundation (1 week)
- [x] XcodeGen project (`project.yml`), Swift 6 strict concurrency, macOS 14
- [x] Local package skeleton: Core, VFS, Providers, Operations, Features, UI
- [x] `FileSystemProvider` protocol + shared contract suite + in-memory reference provider
- [x] CI: lint, package tests, app build+test (GitHub Actions). *Runs on every push to main (Xcode 26.3 on `macos-15`, older than a current local Xcode).*
- [x] Lint/format config (SwiftLint strict, SwiftFormat)
- [x] Ad-hoc Release build script (zip + DMG) and Gatekeeper instructions (ADR 0002 amendment: no Apple Developer account)
- [x] Update check against GitHub Releases (replaces Sparkle; seam: `UpdaterService`)

## M1 Local dual-pane MVP (4–6 weeks)
- [x] Local provider (passes contract suite), FSEvents watch
- [x] Benchmark: `LocalProvider.list` of 100k entries, first batch ~3 ms, full ~0.35 s (release)
- [x] Two panes with virtualized `NSTableView`, diffed updates, columns, sorting
- [x] List and tree modes (tree = Finder-style in-place expansion, → / ←)
- [x] Keyboard navigation: Tab between panes, Enter, Backspace; history back/forward
- [x] TC-style F-keys: F5–F8 (plus ⇧F6/F2, ⇧F8). *F3 view / F4 edit come with the M6 viewer and editor.*
- [x] Tabs, sidebar (Favorites, volumes, recent), path bar. *Recent folders are in memory until persistence (GRDB) lands.*
- [x] Live refresh via FSEvents (debounced)
- [x] Quick Look on Space / ⌘Y
- [x] Hidden files toggle
- [x] Folder sizes on demand (⌥Space / ⌥⌘S)
- [x] Benchmark: 100k entries through the pane pipeline: first rows ~0.11 s, full ~1.7–1.8 s (release, `PaneBenchmarkTests`)

## M2 File operations (3–4 weeks)
- [x] Copy / move / delete (Trash by default) / rename, new folder and file. *Rename edits the name in place; the dialog remains only where a rename is a copy and a delete (S3), and to explain an invalid name.*
- [x] Operation queue: progress, speed, pause, cancel
- [x] Conflict dialog: replace, skip, rename (keep both), apply to all
- [x] Drag & drop between panes and with Finder; undo/redo for copy, move, rename, new items and Trash
- [x] Benchmark: copy 10k small files: engine ~1.45 s vs `FileManager.copyItem` ~1.25 s and `ditto` ~1.7 s (≈1.17×; Finder itself can't be scripted, see `CopyBenchmarkTests`)

## M3 Remote I (4 weeks)
- [x] SFTP (password, keys, ssh config), FTP/FTPS. *Implicit FTPS and SSH password login have no
  integration test (test servers can't do them); ECDSA keys unsupported (Citadel).*
- [x] Connection manager, secrets in Keychain
- [x] Edit remote file locally with auto-upload on save (F4; conflict check against the server)

## M4 Remote II (4–6 weeks)
- [x] S3 and compatible stores (B2, R2, MinIO), WebDAV, SMB — tested against moto and wsgidav; a manual check against real R2/MinIO and a Mac file share is still pending
- [x] Google Drive and Dropbox via OAuth (API quotas, Google app verification) — tested against in-memory fakes; a real-account check needs the client ids in `Config/Secrets.xcconfig`, and Google app verification is still open

## M5 Power tools (3–4 weeks)
- [x] Folder compare & sync (size / date / hash; one-way and two-way; dry-run preview)
- [x] Batch rename: patterns, counters, regex, case changes, preview
- [x] Search by name and content (Spotlight locally, own traversal for remote)

## M6 Viewers & integrations (3 weeks)
- [x] Archives as folders, create archive
- [x] Built-in viewer and simple text editor with highlighting
- [x] Open terminal here (Terminal, iTerm, Ghostty), Git status column
- [x] ⌘K command palette, Quick Open
- [x] App uninstaller (app + leftovers in `~/Library`)

## M7 Extensibility & polish (4+ weeks)
- [x] Plugin system (JavaScriptCore) for commands (ADR 0016)
- [x] File systems provided by JS plugins: HTTPS to approved hosts, Keychain secrets (ADR 0019)
- [x] Themes, keymap editor, file-based config
- [x] Mount remote as disk: local WebDAV server + `mount_webdav` (replaces File Provider, ADR 0017; real-mount checks pending)
- [x] Onboarding, en/uk localization
- [x] Licensing: none, the app is free and open source (ADR 0002 amendment)
- [x] Website
- [x] Right-click menu in the panes, keyboard shortcuts block in the sidebar
- [x] View modes: list, icons, grid, with a size control per mode
- [x] Pin local folders to the sidebar's Favorites (right-click, ⌃⌘T, drag and drop)

## Top risks
- **Large directories:** async batched listing, incremental diffed table updates from day one.
- **Operation reliability:** temp file + atomic rename (enforced by the VFS contract), resume for big transfers.
- **Permissions:** Full Disk Access, TCC prompts, xattrs/ACLs (`copyfile` with `COPYFILE_ALL`).
- **Cloud APIs:** rate limits, S3 has no real folders, Google Drive allows duplicate names.

# Roadmap

Estimates assume full-time work by one developer. For evenings-only work, multiply by about 2.5–3.
A useful MVP (M1–M3) is about 3 months away. A version comparable to ForkLift is 6–8 months away.

## M0 Foundation (1 week)
- [x] XcodeGen project (`project.yml`), Swift 6 strict concurrency, macOS 14
- [x] Local package skeleton: Core, VFS, Providers, Operations, Features, UI
- [x] `FileSystemProvider` protocol + shared contract suite + in-memory reference provider
- [x] CI: lint, package tests, app build+test (GitHub Actions). *Not yet run on GitHub: no remote yet.*
- [x] Lint/format config (SwiftLint strict, SwiftFormat)
- [ ] Developer ID signing + notarization pipeline (ADR 0002, needs Apple Developer account)
- [ ] Sparkle integration (seam exists: `UpdaterService` / `NoopUpdater`; dependency pending approval)

## M1 Local dual-pane MVP (4–6 weeks)
- [x] Local provider (passes contract suite), FSEvents watch
- [x] Benchmark: `LocalProvider.list` of 100k entries, first batch ~3 ms, full ~0.35 s (release)
- [x] Two panes with virtualized `NSTableView`, diffed updates, columns, sorting
- [x] List and tree modes (tree = Finder-style in-place expansion, → / ←)
- [x] Keyboard navigation: Tab between panes, Enter, Backspace; history back/forward
- [ ] TC-style F-keys (F3–F8 need M2 operations)
- [x] Tabs, sidebar (Favorites, volumes, recent), path bar. *Recent folders are in memory until persistence (GRDB) lands.*
- [x] Live refresh via FSEvents (debounced)
- [x] Quick Look on Space / ⌘Y
- [x] Hidden files toggle
- [x] Folder sizes on demand (⌥Space / ⌥⌘S)
- [x] Benchmark: 100k entries through the pane pipeline: first rows ~0.11 s, full ~1.7–1.8 s (release, `PaneBenchmarkTests`)

## M2 File operations (3–4 weeks)
- [ ] Copy / move / delete (Trash by default) / rename, new folder and file
- [ ] Operation queue: progress, speed, pause, cancel
- [ ] Conflict dialog: replace, skip, rename, apply to all
- [ ] Drag & drop between panes and with Finder; undo for basic operations
- [ ] Benchmark: copy 10k small files within 1.5× of Finder

## M3 Remote I (4 weeks)
- [ ] SFTP (password, keys, ssh config), FTP/FTPS
- [ ] Connection manager, secrets in Keychain
- [ ] Edit remote file locally with auto-upload on save

## M4 Remote II (4–6 weeks)
- [ ] S3 and compatible stores (B2, R2, MinIO), WebDAV, SMB
- [ ] Google Drive and Dropbox via OAuth (API quotas, Google app verification)

## M5 Power tools (3–4 weeks)
- [ ] Folder compare & sync (size / date / hash; one-way and two-way; dry-run preview)
- [ ] Batch rename: patterns, counters, regex, case changes, preview
- [ ] Search by name and content (Spotlight locally, own traversal for remote)

## M6 Viewers & integrations (3 weeks)
- [ ] Archives as folders, create archive
- [ ] Built-in viewer and simple text editor with highlighting
- [ ] Open terminal here (Terminal, iTerm, Ghostty), Git status column
- [ ] ⌘K command palette, Quick Open
- [ ] App uninstaller (app + leftovers in `~/Library`)

## M7 Extensibility & polish (4+ weeks)
- [ ] Plugin system (JavaScriptCore) for commands and providers
- [ ] Themes, keymap editor, file-based config
- [ ] Mount remote as disk (File Provider extension)
- [ ] Onboarding, en/uk localization, website, licensing

## Top risks
- **Large directories:** async batched listing, incremental diffed table updates from day one.
- **Operation reliability:** temp file + atomic rename (enforced by the VFS contract), resume for big transfers.
- **Permissions:** Full Disk Access, TCC prompts, xattrs/ACLs (`copyfile` with `COPYFILE_ALL`).
- **Cloud APIs:** rate limits, S3 has no real folders, Google Drive allows duplicate names.

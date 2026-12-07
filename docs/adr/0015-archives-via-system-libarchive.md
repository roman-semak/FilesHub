# 0015. Archives as folders and Create Archive through the system libarchive

- Status: Accepted
- Date: 2026-12-06

## Context
M6 asks for archives browsed like folders (zip, tar and its compressed forms, 7z, a single `.gz`)
and a "Create Archive" command (zip, tar.gz). CLAUDE.md says archives are providers too.

Options:
- **The system libarchive** (`/usr/lib/libarchive.2.dylib`, 3.7.4 on current macOS). It reads
  zip, tar (gz/bz2/xz/zstd), 7z, rar, cpio, iso and raw compressed streams, and writes zip and pax
  tar with gzip. The SDK ships `libarchive.tbd` but **no headers**.
- **A Swift package** (ZIPFoundation and others): zip only, a new dependency.
- **Apple Archive** (`AppleArchive.framework`): Apple's own `.aar` format, not zip/tar/7z.

## Decision
Use the **system libarchive** through a `CArchive` SwiftPM `systemLibrary` target, like libcurl in
ADR 0008. Its `shim.h` declares only the ~45 functions we call (copied from libarchive 3.7's
headers, whose signatures have been stable through 3.x), and the module map links `archive`.
No new package dependency.

**Reading: `ArchiveProvider` (Providers/Archive)**, read-only.
- On open, one pass over the headers builds an index: implicit parent folders for archives that
  list only files, later entries win (as when extracting), tar hard links point at their target's data.
- Names: UTF-8 when the archive says so; otherwise raw bytes that are valid UTF-8 are taken as
  they are, and anything else is decoded with the DOS code page Windows would have used for the
  user's languages (CP866 for Cyrillic languages, CP437 otherwise). Names are not normalized
  (libarchive on macOS may return NFD), following `VFSPath`.
- Entries with `..` components or absolute paths (`/x`, `C:\x`, `~x`) are **dropped** and logged:
  an archive is untrusted input.
- Reads open the archive again and walk to the entry (libarchive is sequential); byte ranges are
  read and skipped up to the start. Files up to 1 MiB are cached (32 MiB per archive).
  `read` uses `AsyncThrowingStream(unfolding:)`, so decompression only runs as fast as the
  consumer takes chunks.
- Encrypted entries are listed; password-protected zips are unlocked when opened (see "Passwords").
- Capabilities: `randomAccess` only. `write`, `move`, `delete`, `makeDirectory` throw `unsupported`.
- `.gz` / `.bz2` / `.xz` that aren't `.tar.*` are opened in libarchive's "raw" mode as one file
  named without the extension; its size is counted when the archive is opened.
- The archive file is read **through the outer provider**: on the local disk in place; anywhere else
  (a server, or an archive inside an archive) it is first downloaded to a temp file. That download
  can be cancelled, leaves nothing behind on failure, and the temp file is deleted when the last
  provider using it is released.

**Passwords** (follow-up, 2026-12).
- libarchive decrypts only zip (ZipCrypto, WinZip AES) via `archive_read_add_passphrase`. Encrypted
  7z/rar, including 7z with encrypted names, fail with an "unsupported encryption" error and no
  prompt. Creating encrypted archives is out of scope.
- On open, if the zip has encrypted entries, `ArchiveUnlocker` tries a remembered password, then
  asks through `ArchivePasswordPrompter` (Connections; the UI's `AuthPromptCenter` shows it in the
  connection password sheet). Each candidate is verified by decrypting the smallest encrypted
  entry; a wrong one is asked again, 3 times at most; Cancel ends without an error alert.
  A typed password is tried as given, then in its NFC and NFD forms (zip passwords are raw bytes
  and archivers differ); the form that works is kept and, if asked, remembered.
- The password lives in memory with the `ArchiveProvider` (a buffer wiped on release; Swift
  `String` copies can't be wiped). "Remember in Keychain" (off by default) stores it via
  `SecretStore` under a SHA-256 of provider id + path + size + mtime, never the password or the
  path. It is never logged, put in an error, UserDefaults or a file.

**The seam: `ArchiveService` (VFS).** UI and Operations must not import Providers, so VFS gets a
small protocol: `canOpen(name:)`, `open(_:in:)` and `makeEncoder(format:)`. The app injects
`LibArchiveService`. VFS also defines `ArchiveFormat`, `ArchiveEntryHeader` and `ArchiveEncoder`.

**Creating: `OperationRequest.createArchive` (Operations).** One queued operation with
progress, pause and cancel, like a copy.
- The planner walks the items: folders come first, symlinks are kept as links, sockets and devices
  are left out.
- The encoder turns entries into bytes **in memory**: libarchive's write callback fills a buffer
  that each call drains. The engine writes those bytes through the destination provider's
  `FileWriter`. So a local archive gets the usual `.<name>.dpart` + atomic rename, and a remote
  one gets the provider's atomic upload. This replaces "build in a local temp file, then copy":
  there is no second copy and no temp file to clean up, and the guarantees are the same.
- The whole archive is **one step**: an error (with "Skip") or a cancel anywhere aborts the writer,
  so nothing is left behind. "Retry" starts the archive again.
- An existing archive at the target is a normal conflict (replace / keep both / skip). It is never
  overwritten without an answer.
- A file whose size changes while it is packed fails the archive (`sizeChanged`). The header
  has already promised a size.
- Undo moves the created archive to the Trash, like a copy.

**UI.** Return or a double-click on a file whose extension looks like an archive opens it in the same
tab. ⌃PageDown ("Open as Archive") tries any file. The path bar shows `📦 archive.zip › inner ›
path`. Going up from the archive's root brings back the containing folder, with the cursor on the
archive. "Create Archive…" (⌥F5) asks for a name, a format, and whether the archive goes to the
other pane (the default, as in Total Commander) or to this folder. Copying out of an archive is a
normal F5.

## Consequences
- No new dependency; formats follow what Apple's libarchive build supports (7z read works on
  macOS 14+). If Apple ever drops libarchive, a vendored build behind the same `CArchive` module is
  the fallback.
- A hand-written header can drift from the library. That is mitigated by using only long-stable
  3.x functions and covering every one of them in tests.
- Random access is O(position in the archive). That's fine for browsing and copying; the small-file
  cache covers repeated previews.
- Files inside an archive opened with Return use the remote-edit flow (a temporary local copy).
  Saving them back fails, because the archive is read-only.

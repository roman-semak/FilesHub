# M4 plan: remote II (S3, WebDAV, SMB, Google Drive, Dropbox)

Status: **accepted** (autonomous mode, 2026-12-05). ADRs 0010–0013 are Accepted.
One commit per step, tests in the same commit, push after `check` passes.

## Decisions to approve

| ADR | Decision | Alternatives rejected |
|-----|----------|-----------------------|
| 0010 | **S3 via Soto** (`SotoS3` only, pinned exact): SigV4, multipart upload, pagination, custom endpoint + path-style addressing for MinIO, B2 and R2. Soto is already on CLAUDE.md's dependency list. | Hand-written SigV4 on URLSession: less code to pull in, but every S3 quirk has to be handled by us. |
| 0011 | **WebDAV on URLSession**, no dependency: `PROPFIND` (Depth 1) parsed with `XMLParser`, `PUT` to `.dpart` then `MOVE`, `MKCOL`, `DELETE`, `COPY`. Basic and Digest auth through `URLCredential`. | A third-party WebDAV library: none of them is maintained and Swift 6 ready. |
| 0012 | **SMB = a system mount (NetFS) + `LocalProvider` on the mount point**, wrapped as `SMBProvider` with its own id. `NetFSMountURLAsync` mounts it, and unmount happens on disconnect. Finder, Spotlight and `copyfile` work as usual. | libsmb2 (LGPL, C, a second SMB stack next to the system's own). |
| 0013 | **Cloud OAuth without SDKs**: `ASWebAuthenticationSession` + PKCE, redirect through a custom URL scheme `dualpane://oauth`, refresh tokens in the Keychain, REST over URLSession. | The Google and Dropbox SDKs: large, Obj-C-era, and unnecessary for files only. |

Approvals needed besides the ADRs:
- **Dependency:** Soto (`soto` package, product `SotoS3` only).
- **project.yml / Info.plist:** the `CFBundleURLTypes` entry for `dualpane://` (OAuth redirect).
- **Test servers, local and without Docker:**
  - `moto[server]` (S3) and `wsgidav` (WebDAV), installed with pip into `Tests/Integration/.venv`;
  - `servers.sh` starts them next to sshd and pyftpdlib.
- **Your part:**
  - register a Google Cloud OAuth client (Desktop app) and a Dropbox app (PKCE, no secret needed);
  - the client IDs go in a gitignored `Secrets.xcconfig` (CI builds without it, cloud kinds hidden).
  - Google: the full `drive` scope is "restricted" and needs a security assessment before publishing. Until then, test users only.

## Steps

| # | Step | Where | Key tests |
|---|------|-------|-----------|
| 1 ✅ | ADRs 0010–0013, test servers in the venv (moto, wsgidav), `servers.sh` + env | docs, Tests/Integration | servers start, env file has S3/WebDAV entries |
| 2 ✅ | Connections: kinds `s3`, `webdav`, `webdavs`, `smb`, `gdrive`, `dropbox`; `AuthMethod.accessKey` (key id + secret in Keychain) and `.oauth`; profile fields `endpoint`, `region`, `bucket`, `pathStyle`; JSON store v2 with migration from v1 | Connections | v1 → v2 migration, no secret in JSON, per-kind validation |
| 3 ✅ | `S3Provider` (Soto): buckets as root folders (or one bucket), prefixes as folders, "folder" = `name/` marker on mkdir, list with delimiter + pagination, multipart upload (≥ 8 MB parts) with abort on cancel, server-side copy behind `.nativeCopy`, move = copy + delete (not atomic, said so in capabilities) | Providers | contract vs moto; empty-folder marker; 10k keys paginated; cancel aborts multipart (no orphan parts) |
| 4 ✅ | `WebDAVProvider`: PROPFIND parser (Apache, nginx, Nextcloud fixtures), `.dpart` + MOVE `Overwrite: F/T`, cert trust reusing the FTPS store, redirects | Providers | contract vs wsgidav (http + https); parser fixtures; 401 → password prompt |
| 5 ✅ | `SMBProvider`: NetFS mount (`smb://user@host/share`), password from Keychain, mount under the system's default location, unmount on disconnect; everything else delegated to `LocalProvider` | Providers | unit tests with a fake mounter; manual check against a Mac's File Sharing (no SMB test server without root) |
| 6 ✅ | OAuth core: `OAuthClient` (PKCE, `ASWebAuthenticationSession`, token refresh, 401 → refresh → retry once), token store in Keychain, `dualpane://oauth` handling | Connections + App | PKCE vectors (RFC 7636); refresh flow with a stub URLProtocol; expired refresh token → re-login prompt |
| 7 ✅ | `DropboxProvider`: path-based API, `list_folder` + `continue`, upload sessions for > 150 MB, `content_hash`, rate-limit `Retry-After` | Providers | stub-server tests (URLProtocol) incl. 429; manual against a real account |
| 8 ✅ | `GoogleDriveProvider`: id-based, path → id cache, **duplicate names shown as `name (2)` with a warning badge** (quirk modelled, not hidden), Google Docs listed as exports (`.docx`/`.xlsx`/`.pdf`, read-only), shortcuts, trash = Drive trash | Providers | stub tests for duplicates, exports, paging; manual against a test account |
| 9 ✅ | UI: per-kind editor fields (endpoint/region/bucket, "Sign in with Google/Dropbox" button), capability-aware commands (e.g. no rename where not supported), cloud badges in the sidebar | UI + App | view-model tests; editor validation per kind |

Step 2 notes:
- The S3 access key id lives in the profile's `user` field (AWS treats it as an identifier); only the secret access key and OAuth refresh tokens go to the Keychain.
- SMB got a `share` field.
- The first save after an upgrade keeps the old file as `connections.v1.json`, because an older DualPane refuses a v2 file.
- The registry throws `unsupportedKind` for kinds whose provider isn't built yet, and the editor doesn't offer them until step 9.

Step 3 notes:
- Soto 7.17.0, `SotoS3` only.
- New VFS flag `moveIsCopy`: move is copy + delete. A folder is copied completely before anything is deleted, so a failure leaves the source whole.
- When a file and a folder share a name (`a` and `a/…`), the folder wins and the file is logged.
- Bucket creation asks `HeadBucket` first, because us-east-1 answers 200 for a bucket you already own.
- Pagination is tested with 1,050 keys in pages of 100 (the same code path as 10k keys in pages of 1000, but much faster on moto).
- Large-object copy (over 5 GiB via `UploadPartCopy`) is tested with small limits.
- Still to do by hand: a run against real R2 or MinIO, and a custom-CA endpoint (self-signed TLS isn't supported yet).

Step 4 notes:
- Uploads are spooled to a local temp file, then sent with `PUT` to `.dpart` and renamed with `MOVE`. The spool lets URLSession resend the file after a 401.
- Copy and move happen on the server (`COPY`/`MOVE`), and the target is checked afterwards. wsgidav decodes `Destination` before splitting it, so `a?b` turns into `a`; that is now an error instead of a silent success.
- Redirects keep their method, but only on the same host.
- The test servers needed a larger cheroot queue (`request_queue_size` 256), because parallel TLS handshakes were being dropped.

Step 5 notes:
- `SMBMounter` protocol. The real one is `NetFSMounter`: no system UI, guest login when there is no user, and a share that is already mounted is reused and never unmounted.
- A share that disappears (ejected in Finder, or the server dropped it) is mounted again on the next call.
- No `.trash` (the UI asks before a permanent delete) and no `.watch` (FSEvents doesn't report remote changes).
- Errors carry share paths, not `/Volumes/...`.
- **Not checked by hand yet:** a mount against a Mac with File Sharing turned on (needs Roman's machine settings).

Step 6 notes:
- `OAuthSession` (Connections) does the sign-in with PKCE and state checking.
- Concurrent requests share a single refresh.
- A 401 triggers one refresh and one retry.
- `invalid_grant` means the user has to sign in again, through the browser if one is available.
- Rotated refresh tokens are saved.
- `CloudService` holds the Google and Dropbox endpoints.
- `WebAuthenticationBrowser` (UI) wraps `ASWebAuthenticationSession`.
- Client ids: `Config/Base.xcconfig` pulls in `Config/Secrets.xcconfig` (gitignored) with `#include?`, and the ids reach Info.plist from there.
- No URL-scheme registration is needed: the session catches the redirect itself.

Step 7 notes:
- `DropboxProvider` (Providers/Dropbox) runs on `OAuthSession` with the API v2 over URLSession.
- Listing is `list_folder` followed by `list_folder/continue`, one batch per page.
- Reads are ranged requests pinned to `rev:…`, so a file changed mid-read can't come back mixed.
- Uploads:
  - Up to one chunk (16 MiB) a file goes up with a single `files/upload`.
  - Above that it goes through an upload session.
  - Memory holds at most one chunk.
  - Each call carries the `content_hash` of its bytes, and the whole file's hash is compared after commit.
  - No `.dpart`, because Dropbox commits atomically.
- Server-side copy is `copy_v2`. Overwriting goes through `.<name>.dpart`, then the old file is deleted, then the copy is renamed. A failed rename keeps the `.dpart`.
- Move is atomic (`move_v2`).
- Paths are case-insensitive, so a case-only rename is allowed.
- Dropbox creates missing parents itself. The provider checks the parent first anyway.
- 429/503 wait for `Retry-After` (at most 60 s, otherwise 1-2-4 s) and retry up to 5 times. Other errors are not retried, so a write is never done twice.
- `Dropbox-API-Arg` is ASCII-escaped (`\uXXXX`).
- Tests run against `FakeDropbox`, an in-memory Dropbox on `StubHTTP` (now public in ConnectionsTestSupport). They cover:
  - the full contract suite;
  - 429/503;
  - token refresh;
  - sessions;
  - cancellation;
  - errors mid-way;
  - integrity checks.
- The test against a real account is still pending: it needs an app key in `Config/Secrets.xcconfig`.
- There is no Trash (deleted files can be restored on dropbox.com) and no watch.

Step 8 notes:
- `GoogleDriveProvider` (Providers/GoogleDrive) runs on `OAuthSession` with the Drive API v3 over URLSession. Only My Drive (`root`) is shown. Shared drives and "Shared with me" are not listed yet, although every call sends `supportsAllDrives=true`.
- Paths become ids by listing each folder (`'<id>' in parents and trashed = false`, ordered `name,createdTime`, with page tokens). The listings are cached in the actor:
  - The provider's own changes update the cache right away.
  - A `404` drops the parent's listing.
  - Listings expire after 30 s (`listingLifetime`) to catch changes made elsewhere.
  - `list()` always fetches fresh.
- Duplicate names are listed, not hidden:
  - In Drive order, the oldest item keeps the name and the next ones become `a (2).txt`, `a (3).txt`.
  - A number that's already taken by a real name is skipped.
  - `GoogleDriveProvider.isDuplicate(_:)` tells the UI which items to badge (step 9).
  - Reading, renaming, trashing and deleting a duplicate are allowed, since they work by id. Renaming one is how the user fixes it.
  - Writing or copying onto a duplicated name is refused with `GoogleDriveError.ambiguousName`.
- Google Workspace files:
  - Docs, Sheets, Slides and Drawings are listed as `.docx`, `.xlsx`, `.pptx` and `.pdf` with no size.
  - Reads go through `files/{id}/export`. It has no Range, so the whole export is fetched (Drive caps it at 10 MB) and then sliced.
  - Overwriting one is refused (`readOnlyExport`). Renaming, server-side copy, trash and delete are allowed, but a new name must keep the extension (`exportExtensionRequired`).
  - Forms, Sites, My Maps, Jamboards and Apps Script have no useful export and are not listed. A recursive delete of a folder still removes them, which is why Trash is the default.
- Shortcuts show as their target:
  - A folder shortcut lists the target folder, and a file shortcut reads the target.
  - Move, trash and delete act on the shortcut itself.
  - Writing through a shortcut is refused (`shortcutIsReadOnly`).
- `/` in Drive names is shown as `／`, and names that can't be path components are skipped (logged).
- Uploads are resumable sessions in 8 MiB chunks (multiples of 256 KiB), and memory holds one chunk:
  - Every chunk but the last is answered with `308`. If Drive confirms fewer bytes than were sent, the rest is sent again.
  - The file appears only when the last chunk is in, so there's no `.dpart`.
  - Overwriting sends new content to the existing id (`PATCH …?uploadType=resumable`), so the id and Drive's revisions are kept.
  - `modifiedTime` comes from `WriteOptions.modified`.
  - Right before the last chunk of a new file, the folder is searched for the name again, so a file made elsewhere in the meantime doesn't get a silent twin.
  - `md5Checksum` is compared after the commit. A new file that doesn't match is deleted; an overwritten one can't be rolled back and is reported.
  - A failed or cancelled upload discards its session (`DELETE` on the session URL).
- Reads are ranged `alt=media` requests in 16 MiB chunks after a fresh `files.get`. Unlike Dropbox's `rev:`, they aren't pinned to a revision, so a file replaced mid-read could come back mixed.
- Move and rename are one atomic `files.update` with `addParents`/`removeParents`.
- Server-side copy is `files/{id}/copy`. Overwriting goes through `.<name>.dpart`, as on Dropbox.
- `delete` is permanent (`files.delete`). `trash` sets `trashed: true` and returns no location, because items are restored on drive.google.com.
- Rate limits:
  - `429`, and `403` with `userRateLimitExceeded` or `rateLimitExceeded`, wait for `Retry-After`, otherwise 1-2-4 s (at most 60 s).
  - They're retried up to 5 times. Other errors are not retried.
- Errors map as `404` → notFound, other `403` → permissionDenied and `storageQuotaExceeded` → "Drive is full".
- Wired in the app the same way as Dropbox: a context only when `DualPaneGoogleClientID` is set.
- Tests run against `FakeGoogleDrive`, an in-memory Drive on `StubHTTP` (ids, multiple parents, duplicate names, `q` parsing, paging, exports, shortcuts, resumable sessions, trash). They cover:
  - the full contract suite;
  - duplicates, exports, shortcuts and paging;
  - 429 and 403 rate limits;
  - token refresh;
  - chunking, including partly confirmed chunks;
  - cancellation and errors mid-upload;
  - md5 mismatch;
  - trash and the `.dpart` copy.
- Not verified: no run against a real Google account (this build has no OAuth client id). In particular untested against the real API:
  - the `308`/`Range` handling;
  - `orderBy=name,createdTime` collation;
  - the 10 MB export cap;
  - shortcut fields.

Step 9 notes:
- `ServerEditorModel` (UI) holds the editor's rules, so they are tested without a view:
  - fields per kind: S3 shows endpoint, region, bucket, path style, access key id and secret; WebDAV host, port, user, password and path; SMB host, share, user and password; Google Drive and Dropbox only "Sign in with …" and the start folder;
  - the saved profile drops fields of other kinds (a host typed before switching to Dropbox isn't kept), and an unnamed server is named after its host, bucket or service;
  - validation messages come from `profile.issues`, plus "the port must be a number".
- The password or secret access key typed in the editor goes to the Keychain only (`password` or `secretAccessKey`). Left empty, the connection asks as before. "Test Connection" saves a typed secret first, because providers read it from the Keychain; cancelling a new server removes all of its secrets and sign-ins again.
- Sign-in: new `CloudAccounts` protocol in UI, implemented in App by `CloudSignIn` (`OAuthSession` + `WebAuthenticationBrowser` + Keychain). Signing in or out closes the live connection. Closing the browser (`OAuthError.cancelled`) just goes back to "signed out", and doesn't show an alert when connecting either.
- The account name isn't fetched yet: the editor shows "Signed in" without an e-mail address.
- Cloud kinds without a client id aren't offered for new servers. A saved server of such a kind still opens in the editor, with a note that this build isn't set up for the service; VoiceOver says so in the sidebar too.
- Commands check capabilities (`PaneCommand.isSupported`): rename needs `.move`, new folder `.makeDirectory`, new file and paste `.write`, Trash and delete `.delete`, F6 `.move` on the same file system or `.write` + `.delete` across. Unsupported menu items are disabled, and their keys beep.
- `.moveIsCopy` (S3) on either side of a move: the F6 and rename dialogs say the move is a copy and then a delete. A pasted or dropped move, which has no dialog, asks once first (Return moves, Escape cancels).
- Sidebar and Connect to Server list show an icon per kind (`cloud`, `externaldrive.connected.to.line.below`, `server.rack`), with the kind in the VoiceOver label.
- Not checked by hand yet: the sheets themselves (layout, the browser sign-in against real accounts).

Then: tick M4 in ROADMAP and CLAUDE.md.

## Risks
- **Google verification** for the full `drive` scope can take weeks. The provider works for test users meanwhile.
- **S3 has no folders and no atomic rename.** Move = copy + delete; a failure mid-way leaves both copies. That's reported, never silently "fixed".
- **Moto ≠ AWS.** It differs in edge cases (multipart, error codes). A manual run against real R2 or MinIO before ticking.
- **SMB via the system mount:** the share shows up in Finder too, and permissions follow the mount. Simple and robust, but the provider is less "ours".
- **Rate limits** (Drive, Dropbox): back-off with `Retry-After`. The operation queue's per-server concurrency must stay low (2).
- **OAuth client IDs** can't be kept secret in a desktop app. PKCE is designed for that, and nothing confidential is shipped.

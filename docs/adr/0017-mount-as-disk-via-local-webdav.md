# 0017. Mount as disk through a local WebDAV server

- Status: Accepted
- Date: 2026-12-07

## Context
"Mount remote as disk" lets any app (Finder, Preview, an editor, Terminal) open files on an SFTP
server, a bucket or an archive as if they were local. The macOS way is a File Provider extension,
but it needs an App Group and a provisioning profile, which need an Apple Developer account. The
owner has none (ADR 0002 amendment). macOS already ships a kernel WebDAV client (`webdavfs`,
`mount_webdav`) that Finder uses for "Connect to Server". So DualPane serves the provider over
WebDAV on the loopback interface and lets the system mount it.

## Decision
New package `Packages/Mount` (Core + VFS; Network.framework and NetFS; no dependency).

- **Server** (`WebDAVServer`, actor): `NWListener` bound to `127.0.0.1` on a random free port
  (`requiredLocalEndpoint`, `acceptLocalOnly`). Each mount gets its own server. The provider folder
  is published at `http://127.0.0.1:<port>/<volume name>/`; the system names the volume after the
  last path component.
- **HTTP/1.1** is our own minimal parser (`HTTPRequestHead`, `HTTPInput`, `RequestBody`):
  16 KiB head, 100 headers, no obs-fold, no `Content-Length` together with `Transfer-Encoding`,
  only `chunked` as a coding, 4 KiB chunk lines, 256 KiB for XML bodies. Malformed input gets
  400/431/501/505 and the connection closes. Keep-alive, `Expect: 100-continue`.
- **Methods** (`DAVHandler`, network-free, tested directly): `OPTIONS` (DAV 1, 2), `PROPFIND`
  Depth 0/1 (infinity and a missing Depth are refused with `propfind-finite-depth`; a Depth 1
  listing is streamed batch by batch with chunked encoding), `GET`/`HEAD` with one `Range`
  (several ranges → whole file; 416 when unsatisfiable; no ranges if the provider lacks
  `randomAccess`), `PUT`, `MKCOL`, `DELETE`, `MOVE`, `COPY`, `LOCK`/`UNLOCK`, `PROPPATCH`.
- **Paths**: every name is percent-encoded (everything but RFC 3986 unreserved) on the way out and
  decoded per component on the way in; `..`, an encoded `/` and NUL are refused. Hrefs are escaped
  for XML. If a non-ASCII name isn't found byte for byte, the single sibling with the same NFC form
  is used (macOS may ask in NFD for a name the server stores in NFC).

### Writes and data safety
- `PUT` streams the body straight into the provider's `FileWriter` and commits only after the last
  byte; a cut-off, malformed or cancelled body aborts the writer, so no partial file appears
  (`.dpart` + rename on disk-like providers, multipart completion on object stores; ADR 0003).
- `PUT` replaces an existing file: that is WebDAV's meaning, and the system client depends on it
  (it creates a file with an empty `PUT`, then uploads the content when the file is closed). The
  old content stays until the new body is complete. `If-None-Match: *` forbids replacing (412).
  The conflict policy here is the user's own choice in Finder ("Replace").
- `MOVE`/`COPY` with `Overwrite: T` never delete the destination first: it is renamed to a hidden
  `.<name>.<id>.dpbak`, the new item is put in place, then the backup is removed; on failure the
  backup is renamed back. File-over-file `COPY` uses the writer's atomic overwrite. `Overwrite: F`
  → 412. `COPY` is read → write (any provider), honouring `Depth: 0`.
- `DELETE` is permanent and recursive for folders (WebDAV has no other delete). Network volumes
  have no Trash; Finder asks "delete immediately?" before it sends one. Read-only providers get 403
  for every write method.

### Finder metadata
macOS stores extended attributes and resource forks on WebDAV volumes as AppleDouble files
(`._name`) and view settings as `.DS_Store`. Writing those to the remote litters it for everyone
else; refusing them makes Finder fail copies (error -36). Decision: names starting with `._`, plus
`.DS_Store`, `.localized`, `.metadata_never_index*` and `.ql_disablethumbnails`, live in an
in-memory overlay per mount (`MetadataOverlay`, 8 MiB per file, 64 MiB per mount, else 507) and
never reach the provider. They follow renames and deletes of their folder and vanish on unmount,
so tags, quarantine flags and other xattrs set through the mount are not kept. Remote files with
these names are hidden from the mount. `MKCOL` of `.Trashes`, `.Spotlight-V100`, `.fseventsd`,
`.TemporaryItems` is refused (403), which macOS handles quietly.

### Locks and properties
`mount_webdav` mounts read-only unless the server supports `LOCK`. Locks are in memory
(`LockTable`): exclusive write locks with a timeout (default 600 s, at most 3600 s), refresh via the
`If` header, `UNLOCK` always succeeds. They are bookkeeping, not enforcement: the mount has exactly
one client. `LOCK` on a missing name creates an empty file (RFC 4918 §9.10.4). `PROPPATCH` answers
200 for every property and stores nothing. Free space is unknown for providers, so the root reports
`quota-available-bytes` = 1 TiB (Finder refuses to copy onto a volume that reports none).

### Security
- Loopback only: the socket is bound to 127.0.0.1 and a connection whose peer isn't a loopback
  address is dropped. The `Host` header must name `127.0.0.1:<port>` or `localhost:<port>`
  (421 otherwise), against DNS rebinding from a browser.
- Each mount gets random credentials (`MountCredentials.random()`: user `dualpane-<8 hex>`, 32
  random bytes as password), held only in memory by the server and passed once to the mounter.
  Every request needs them. Digest (MD5, `qop=auth`) and Basic are both offered; the system client
  picks Digest, so it doesn't log "credentials sent insecurely" (`man mount_webdav`, `-s`).
  Comparisons are constant-time. `MountCredentials` redacts the password in `description`.
- **How credentials reach the mount**: `NetFSMountURLAsync(url, nil, user, password, …)` with
  `kNAUIOptionNoUI`, the same NetFS call as SMB (ADR 0012). The values are CFStrings in memory: they
  are not in the URL, a process's arguments, a file, the Keychain or a log. `mount_webdav` has no
  option to read credentials from a descriptor (only `-i`, interactive), so shelling out would have
  meant a URL with user info or a prompt. How NetFS's `http.bundle` hands them on to `webdavfs`
  internally is the system's business and was not inspected.
- Logs say method and status only, never paths, names or URLs.

### Lifecycle
- `MountService` (actor, one per app): start the server, mount, remember `MountedVolume` (id, name,
  provider id, root, mount point; no secrets). Unmount = `FileManager.unmountVolume(withoutUI)`,
  then stop the server. A busy volume stays mounted (and served) unless forced; forcing falls back
  to `unmount(2)` with `MNT_FORCE` (allowed for the user who mounted it).
- The app unmounts everything (forced) when it quits, after the remote-edit check. Disconnecting a
  server in the sidebar unmounts its volumes first. Finder's Eject is noticed through
  `NSWorkspace.didUnmountNotification`: the mount is forgotten and its server stopped.
- A provider error during a request becomes a status (404, 403, 409, 412, 502 for a lost
  connection, 503 when cancelled); the mount stays and the system client shows its own errors.

### UI
"Mount in Finder" and "Unmount from Finder" are window commands (palette, keymap ids
`window.mountInFinder` / `window.unmountFromFinder`, no default shortcut, File menu). Mounting is
offered for remote and archive panes, not local ones or search results. The volume is named after
the folder (the server's name at its root) and opened in Finder. The sidebar lists mounts under
"Mounted in Finder" (click: show in Finder; menu: Unmount).

## Consequences
- Works with any provider and needs no account or signing.
- Performance is that of `webdavfs`: it downloads a whole file into its cache on open and uploads
  it on close, so large files are slow to open and need local cache space. There is no size limit
  of our own (bodies stream); the 64-bit `Content-Length` is the limit.
- No xattrs, tags, resource forks, ACLs or symlinks on the mount (symlinks appear as files; sockets
  and devices are hidden).
- The app's own main thread must not do blocking I/O on its mounted volumes (the server runs in
  the same process). Panes already list volumes asynchronously.
- No test performs a real mount: tests drive the server over loopback with URLSession and use a
  fake mounter; real mounts are a manual check (docs/plans/m7-extensibility-polish.md).

# M3 plan: remote I (SFTP, FTP/FTPS, connections, remote editing)

Design: ADR 0007 (SFTP/Citadel), 0008 (FTP via system libcurl), 0009 (Connections package).
One commit per step, tests in the same commit, push after `check` passes.

| # | Step | Where | Key tests |
|---|------|-------|-----------|
| 1 | Test servers without Docker: `Tests/Integration/servers.sh` runs the system `sshd` as the current user (key auth) and pyftpdlib in a local venv (FTP + explicit TLS, self-signed cert); `DUALPANE_INTEGRATION=1` gate | Tests/Integration | servers start and accept the test user |
| 2 | `Connections` package: `ConnectionProfile`, `ConnectionStore` (JSON, atomic), `SecretStore` + Keychain + fake, `AuthPrompter` | Connections | round trip, no secret in JSON, Keychain add/read/delete (temp service) |
| 3 | `SSHConfig` and `KnownHosts` parsers | Connections | patterns `*`/`?`/`!`, first match wins, `~` expansion, hashed hosts, `[host]:port` |
| 4 | `SFTPProvider`: connect, auth (password, keys + passphrase), host-key check, list/stat/read/write/move/delete/mkdir, reconnect | Providers | VFS contract against sshd; wrong password; changed host key refused; cancel mid-upload leaves only `.dpart`-free state |
| 5 | `FTPProvider` on libcurl: connection pool, FEAT/MLSD/LIST, passive, FTPS explicit/implicit, cert trust, replace without atomic rename | Providers | listing parsers on fixtures (vsftpd, ProFTPD, Pure-FTPd, IIS, FileZilla); VFS contract against vsftpd plain + TLS; back-pressure and cancel |
| 6 | Connect UI: "Connect to Server…" (⇧⌘K), profile editor with "Test connection", sidebar "Servers", open in active pane (the tab gets a pane on the new provider), path bar `sftp://user@host`, password / passphrase / host key / certificate sheets, "Save in Keychain" | UI + App | view-model tests with a scripted prompter; provider ids never contain secrets |
| 7 ✅ | Remote operations polish: per-server concurrency, network errors → retry dialog, reconnect after a dropped connection, refresh panes without watch | Providers + UI | kill the connection mid-copy → retry succeeds |
| 8 ✅ | Edit remote file locally (F4 on a remote file): download to a temp folder, open in the default app, watch, upload on save; if the remote changed meanwhile → conflict dialog; sessions list with "Stop" | Features + UI | save → upload; remote changed → asked; stop cleans the temp copy |

Then: tick M3 in ROADMAP. ✅

Step 8 notes: `Features/RemoteEdit/RemoteEditor` (actor) keeps copies in
`~/Library/Caches/app.dualpane/Edit/<session>/`, watches them through the local provider's FSEvents
watch (1 s debounce) and uploads through the remote provider (`.dpart` + rename). Before each upload
the server file's size and date are compared with the version the copy came from; a difference is a
conflict (Upload Mine / Use Server Version / Not Now). Copies left by a crash go to the Trash at the
next launch instead of being deleted. Uploads don't go through the operation queue: a save is one
small file, and the conflict question differs from the queue's "replace?".

Step 7 notes: per-server concurrency = one multiplexed SSH connection for SFTP, a pool of
`FTPConnectionContext.maxConnections` (4) for FTP. The retry dialog and refreshing unwatched panes
after an operation already existed (M2/step 6). New: dropped connections are "connection lost"
(retryable) in both providers, SFTP removes the `.dpart` of an interrupted upload over a new
connection, and the FTP reply desync is fixed (ADR 0008).

## Risks
- **Citadel**: SFTP edge cases and throughput (pipelined reads may be needed); no ssh-agent.
- **FTP servers**: listing formats, renames that can't overwrite, TLS session reuse. Mitigated by
  fixtures and the contract suite on vsftpd.
- **libcurl TLS backend** (SecureTransport) is deprecated by Apple; fallback is a NIO client.
- **Integration servers are local, not Docker** (decided 2026-12-05): the user-level `sshd` can't do
  password auth (needs root/PAM), so password login is covered by unit tests with a fake transport;
  pyftpdlib has no implicit TLS out of the box. Integration runs locally; CI runs unit tests only.
- **Keychain prompts** in ad-hoc-signed dev builds.

## Not in M3
ssh-agent, ProxyJump, SCP, SMB/WebDAV/S3/cloud (M4), mounting as a disk (M7).

# 0007. SFTP through Citadel (swift-nio-ssh)

- Status: Accepted
- Date: 2026-12-05

## Context
M3 needs SFTP with passwords, private keys (ed25519, ECDSA, RSA, with passphrases), the user's
`~/.ssh/config` and host-key verification. Writing SSH from scratch is out of the question.
The candidates:
- **Citadel**: an SSH/SFTP client on Apple's `swift-nio-ssh`, pure Swift, with async/await.
- **libssh2**: mature C, but a binary dependency, a blocking API and its own crypto/OpenSSL to ship.
- **The `sftp`/`ssh` CLI** over a pipe: no control over host keys or progress, and errors arrive
  as parsed text.

## Decision
Use **Citadel** (it brings `swift-nio`, `swift-nio-ssh` and `swift-crypto`). It is already listed
as the intended SFTP dependency in CLAUDE.md.

- `SFTPProvider` (in `Providers`) is an actor. It owns one SSH connection and its SFTP channel,
  reconnects when the connection drops, and limits parallel requests.
- **Auth:** password, private key file (with passphrase), keyboard-interactive where the server
  asks for a password. **ssh-agent is not in M3:** Citadel has no agent client. It can be added
  later with our own agent-protocol client.
- **Host keys:** checked against `~/.ssh/known_hosts` (read only, hashed entries supported) and
  our own store.
  - An unknown key is shown to the user with its SHA256 fingerprint and accepted once or saved (TOFU).
  - A **changed** key is refused with a warning. Overriding it is an explicit, separate action.
- **Writes:** upload to `.<name>.<random>.dpart`, then rename. Replacing a file uses
  `posix-rename@openssh.com` when the server has it. Otherwise the old file is parked, the new one
  renamed in and the parked one removed (the same pattern as the engine's replace-by-move).
- **Capabilities:** read/write, move, delete, makeDirectory, randomAccess. No watch (servers don't
  push changes; the pane refreshes after operations and on ⌘R). No Trash.

## Consequences
- About five new packages in the dependency graph, all from the Swift server ecosystem
  (Apple and community).
- Must pass the VFS contract suite against a real `sshd` (integration tests).
- Keys held only in an agent (1Password, Secure Enclave) won't work until agent support lands.

## Implementation notes (2026-12-05, Citadel 0.12.1)
- **Transitive fork.** Citadel depends on `Wellz26/swift-nio-ssh`, not Apple's repo. The fork belongs to
  Citadel's maintainer and adds certificate auth and fixes on top of upstream. Its 0.3.8 is a backported
  upstream security fix (ECDSA signature bounds). We pin both Citadel (`exact: 0.12.1`) and the fork
  (`exact: 0.3.8`) in `Packages/Providers/Package.swift`, so an update only happens after review.
- **Keys:** OpenSSH-format ed25519 and RSA keys, with or without a passphrase. **ECDSA and old PEM keys
  are not supported**: Citadel can't parse them. The user gets an error naming the key; for PEM it
  suggests `ssh-keygen -p` to convert.
- **Login** uses our own NIOSSH auth delegate (`SFTPAuthSequence`):
  - keys come first, then the password;
  - a saved secret is tried once, then the user is asked, at most 3 times;
  - secrets are saved to the Keychain only after a successful login.
- **Overwrite:** Citadel can't send `posix-rename@openssh.com` (no SFTP extension requests), so a
  replace parks the old file, renames the new one in, and removes the parked one. If that fails, the
  old file is put back.
- **Listing** arrives in one piece (Citadel reads the whole directory), then is cut into batches.
- **Reads** are sequential, 256 KiB per request. Pipelining for speed over high-latency links is a later
  optimisation.
- `stat` follows symlinks (Citadel has no `lstat`). Listings show symlinks correctly, and delete
  never follows them.
- swift-log, used by Citadel, is bridged to `os.Logger` (`RemoteLogging.bootstrap()`) at warning
  level with private messages. Its default handler would otherwise print remote paths to stdout.
- **Integration tests** run against a user-level `sshd` with key auth only. Password login is covered
  by unit tests of `SFTPAuthSequence`, not end to end.

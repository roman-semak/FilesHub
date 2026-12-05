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

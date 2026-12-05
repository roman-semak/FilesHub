# 0009. Connections package: saved servers, Keychain secrets, interactive auth

- Status: Accepted
- Date: 2026-12-05

## Context
Remote providers need saved connection profiles, passwords and passphrases (Keychain only, per
CLAUDE.md), the user's `~/.ssh/config` and `known_hosts`, and a way to ask the user something
mid-connection: a password, a passphrase, or whether to trust a host key. `UI` must not import
`Providers`, and `Providers` must not import `UI`.

## Decision
A new package, **`Connections`** (depends only on `Core`):
- `ConnectionProfile`: kind (SFTP, FTP, FTPS explicit/implicit), host, port, user, auth method,
  key file, start folder, FTP options. **No secrets** are stored in it.
- `ConnectionStore`: profiles as a JSON file in Application Support, written atomically.
  It is small, readable, and needs no dependency. GRDB can take over later together with history
  and bookmarks.
- `SecretStore` protocol with `KeychainSecretStore` (generic passwords, service
  `app.dualpane.connections`, account = profile id) and an in-memory fake for tests.
- `SSHConfig` (subset: `Host` patterns, `HostName`, `User`, `Port`, `IdentityFile`,
  `IdentitiesOnly`) and a `KnownHosts` reader (including hashed entries).
- `AuthPrompter` protocol: `password(for:)`, `passphrase(for:)`, `trustHostKey(_:)`,
  `trustCertificate(_:)`. Providers call it; the UI implements it with sheets, the same pattern
  as `ConflictResolver`.

Dependency direction: `Core ← Connections ← Providers`, `Connections ← UI`. The app maps a profile to
a provider (`ProviderRegistry`), so each server has one live provider shared by panes and operations.
Provider ids are `sftp:<profile-id>`: no host, user or password in ids or logs.

## Consequences
- One more package in `project.yml` and CI.
- Ad-hoc-signed dev builds may see Keychain "allow access" prompts after each rebuild. Signed
  builds won't.

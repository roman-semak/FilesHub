# 0012. SMB through the system mount

- Status: Accepted
- Date: 2026-12-05

## Context
SMB2/3 is a big protocol (signing, encryption, DFS, Kerberos). macOS ships a solid client used by
Finder. Options:
- **Mount with NetFS** (`NetFSMountURLAsync`) and browse the mount point with `LocalProvider`:
  everything (copyfile, xattrs, FSEvents, Quick Look) works as on a local disk.
- **libsmb2** (LGPL, C): our own SMB stack, no mount, but a second implementation next to the
  system's, plus licence obligations.

## Decision
`SMBProvider` mounts the share with **NetFS** and delegates every call to a `LocalProvider` rooted
at the mount point. It has its own provider id and maps paths so the pane shows `smb://host/share`.

- Password: from the Keychain, passed to NetFS (never on the command line or in a URL that's logged).
- Mount without UI (`kNAUIOptionNoUI`). Errors map to `RemoteError`.
- Disconnect unmounts (`unmount(2)`), unless the share was already mounted before we connected
  (then it is left alone).

## Consequences
- The share also appears in Finder while connected. That is expected on macOS.
- No integration test server: macOS's smbd needs File Sharing (root). There are unit tests with a
  fake mounter, and manual checks against a Mac or NAS.

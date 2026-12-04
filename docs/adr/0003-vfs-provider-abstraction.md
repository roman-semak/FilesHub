# 0003. One VFS abstraction for every file system

- Status: Accepted
- Date: 2026-12-04

## Context
Local disk, SFTP, FTP, SMB, WebDAV, S3, Google Drive, Dropbox and archives must all be browsable,
and files must copy between any pair of them.

## Decision
- `FileSystemProvider` (package `VFS`) is the only way to touch files. It provides streaming batched
  `list`, `stat`, ranged streaming `read`, `write` → `FileWriter`, `move`, `delete`, `makeDirectory`
  and optional `watch`.
- `ProviderCapabilities` declares what a provider supports. Unsupported calls throw `VFSError.unsupported`.
- **`FileWriter` publishes nothing until `commit()`.** Local providers use `.<name>.dpart` plus an atomic
  rename, and object stores use multipart completion. This puts "no half-written files" into the contract.
- `VFSPath` compares by UTF-8 bytes, not Swift's canonical string equality, because NFC and NFD
  names are different files on SFTP and S3.
- Cross-provider copy = `read` stream → `write` stream. Pair-specific shortcuts (APFS `clonefile`,
  S3 server-side copy) are allowed only behind a capability flag and after measuring.
- The shared contract suite (`VFSContract`, 21 capability-gated cases) must pass for every provider.
  `InMemoryProvider` (`VFSTestSupport`) is the reference implementation and the test fake.

## Consequences
- Provider quirks are modelled explicitly (capabilities, `FileItem` optionals), not hidden.
- Adding a provider = implement it + run the contract suite in its test target.

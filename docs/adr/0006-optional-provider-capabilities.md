# 0006. Optional provider protocols: Trash and native copy

- Status: Accepted
- Date: 2026-12-05

## Context
CLAUDE.md requires two things:
- Delete goes to the Trash by default (`FileManager.trashItem`).
- Local copies use `copyfile()` with `COPYFILE_ALL` (xattrs, ACLs, resource forks), preferring
  `clonefile` on APFS.

A `read`/`write` stream can do neither. Both are provider-specific: remote file systems usually
have no Trash, and S3 has its own server-side copy.

## Decision
Add two optional refinements of `FileSystemProvider` in `VFS`, each with a capability flag:

```swift
public protocol TrashingProvider: FileSystemProvider {      // .trash
    /// Moves an item to the Trash. Returns where it went, if known (needed for undo / Put Back).
    func trash(_ path: VFSPath) async throws -> VFSPath?
}

public protocol NativeCopyingProvider: FileSystemProvider { // .nativeCopy
    /// Copies within this provider: metadata-preserving, clone-on-write when possible.
    /// Same guarantees as write: nothing at `to` until done; no overwrite unless `options.overwrite`.
    func copy(_ from: VFSPath, to: VFSPath, options: WriteOptions,
              progress: @Sendable (Int64) -> Void) async throws
}
```

- `FileSystemProvider` itself does not change, so existing and future providers don't have to
  implement either protocol.
- The engine uses `provider as? any TrashingProvider` / `any NativeCopyingProvider` when the
  capability is set.
- `LocalProvider` implements both:
  - `trash` via `FileManager.trashItem`;
  - `copy` via `clonefile` straight to the destination when possible (same APFS volume, no
    overwrite). A clone appears atomically and complete, so it needs no temp file; skipping temp +
    rename halves the time for many small files (10k files: ~1.45 s vs ~2.9 s; FileManager ~1.25 s).
  - Otherwise `copyfile(COPYFILE_ALL)` into `.<name>.<random>.dpart`, `fsync`, then an atomic
    rename. Progress and cancellation go through `COPYFILE_STATE_STATUS_CB`.
- `InMemoryProvider` implements both, so the engine's paths can be tested without the disk.
- The contract suite gets capability-gated cases for both protocols: cancel mid-copy leaves no
  destination, no overwrite without the flag, trash removes the item and returns a location.

## Consequences
- The engine chooses: native copy if source and destination are the same provider instance and
  `.nativeCopy` is set, otherwise streams.
- A future S3 server-side copy plugs into the same protocol.

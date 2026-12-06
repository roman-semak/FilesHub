# 0014. Provider notes on items (annotations)

- Status: Accepted
- Date: 2026-12-06

## Context
Google Drive allows several items with one name in a folder. The provider lists them all and
numbers the later ones (`a.txt`, `a (2).txt`, ADR 0013), and writes onto such names are refused.
The user should see this in the pane, but the UI must never know a concrete provider
(`GoogleDriveProvider.isDuplicate(_:)` is not reachable from `UI`). Other quirks will want the same
thing later (an S3 "folder" that is only a prefix, a WebDAV lock, an FTP entry that couldn't be
parsed fully).

Two shapes were weighed:

1. **An optional field on `FileItem`** (`annotation: ItemAnnotation?`).
   - Every row pays for it, also on the 99.9 % of providers and rows without a note: a larger
     `FileItem` across 100k-row arrays, sorting, diffing and hashing.
   - A listing is streamed in batches. Whether `a.txt` is a duplicate is only known when a later
     page brings the second `a.txt`, so the first batch would be wrong, and fixing it would mean
     re-emitting items.
   - Notes are UI hints, not file metadata, yet they would take part in `FileItem` equality, which
     the operation engine and folder compare use.
2. **An optional provider protocol** (like `TrashingProvider`, ADR 0006).
   - Providers without notes don't implement it and cost nothing: the pane checks a capability
     flag and stops.
   - The provider is asked once the listing is complete, so it answers from a full picture.
   - The answer is a small `Sendable` dictionary holding only items that have a note.

## Decision
Option 2. In `VFS`:

```swift
public struct ItemAnnotation: Hashable, Sendable {
    public enum Severity { case info, warning }
    public let severity: Severity
    public let message: String          // localized, user-visible
}

public protocol AnnotatingProvider: FileSystemProvider {   // capability .annotations
    func annotations(for items: [FileItem]) async -> [VFSPath: ItemAnnotation]
}
```

- `FileSystemProvider` and `FileItem` don't change.
- The call must be cheap and must not send requests: it answers from what the provider already
  knows about listed folders. It doesn't throw; a note that can't be worked out is just missing.
- `PaneViewModel` asks after a folder finished loading and after every later publish (refresh,
  live change, sort, hidden files, tree expansion), with the rows shown, cancelling the previous
  request. While a folder is still loading it does not ask per batch. The result is stored in
  `annotations` and assigned only when it changed.
- The table keeps the dictionary and reloads only the Name cells of rows whose note changed. The
  Name cell shows an SF Symbol badge (`exclamationmark.triangle` for warnings, `info.circle` for
  info) with the message as tooltip and as VoiceOver label (`Warning: …`).
- `GoogleDriveProvider` conforms: an item whose Drive name is shared in its folder gets a warning
  saying so and which name it is shown under. It answers from its listing cache, which the pane's
  `list` has just refreshed.
- `InMemoryProvider` conforms (notes set with `annotate(_:with:)`), so higher layers can test it.
- The contract suite is unchanged: notes are advisory, there is no data-safety invariant to check,
  and an empty answer is always valid.

## Consequences
- A provider adds a note by conforming and setting `.annotations`; the UI needs no change.
- Wrappers (`FaultyProvider`, test wrappers) don't forward the protocol unless they conform
  themselves; without it the pane just shows no notes.
- One extra pass over the rows per publish for annotating providers only (a dictionary lookup per
  row on the provider's actor); nothing for the others.

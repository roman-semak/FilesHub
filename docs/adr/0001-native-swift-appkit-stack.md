# 0001. Native Swift with AppKit panes and a SwiftUI shell

- Status: Accepted
- Date: 2026-12-04

## Context
A dual-pane file manager must scroll 100k-row folders at 60 fps and integrate deeply with macOS:
Quick Look, drag & drop with Finder, FSEvents, Keychain and Full Disk Access. The owner's background
is web frontend (Angular/React).

## Options
| Option | For | Against |
|---|---|---|
| Swift + AppKit/SwiftUI | Fast virtualized tables, native Quick Look, DnD and Finder integration, small binary | New language for the owner |
| Tauri 2 (Rust + web UI) | Reuses frontend skills, cross-platform | Virtualized lists, Finder DnD and Quick Look need workarounds, and the result feels non-native |
| Electron | Fastest start | Heavy. File-manager users reject it |

## Decision
Swift 6 with strict concurrency. SwiftUI for the app shell (windows, sidebar, settings, sheets,
palette). AppKit `NSTableView`/`NSOutlineView` for file panes, wrapped with `NSViewRepresentable`,
because SwiftUI `List`/`Table` do not scale to 100k rows.

## Consequences
- macOS only.
- AppKit patterns (data source/delegate, coordinators) live inside the `UI` package. Non-obvious
  ones get explanatory comments.

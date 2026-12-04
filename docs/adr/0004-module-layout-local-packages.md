# 0004. Logic in local Swift packages, thin app target

- Status: Accepted
- Date: 2026-12-04

## Decision
Packages under `Packages/`: `Core`, `VFS`, `Providers`, `Operations`, `Features`, `UI`. The `App`
target only wires dependencies (it is the one place where concrete providers meet the UI).

Dependency direction (lower layers never import higher ones):

```
Core ← VFS ← Providers
       VFS ← Operations ← Features ← UI ← App
App → Providers (DI wiring only)
```

The Xcode project is generated from `project.yml` by XcodeGen and is not committed.

## Consequences
- `swift test --package-path Packages/<X>` runs fast without the app, and CI runs it as a matrix.
- `UI` cannot import `Providers` (enforced by `Package.swift`), so panes only see the protocol.
- Each package with user-visible strings ships its own `Localizable.xcstrings` (en, uk) and uses
  `String(localized:bundle: .module)`.

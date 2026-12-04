# DualPane

A native macOS dual-pane file manager: keyboard-first, fast on huge folders, with local, remote and cloud file systems behind one VFS abstraction.

See [CLAUDE.md](CLAUDE.md) for the architecture rules and [docs/ROADMAP.md](docs/ROADMAP.md) for the milestones.

## Requirements

- macOS 14+, Xcode 16+ (Swift 6)
- `brew install xcodegen swiftlint swiftformat`

## Commands

```bash
xcodegen generate                                         # after any project.yml change
xcodebuild -scheme DualPane -destination 'platform=macOS' build
xcodebuild -scheme DualPane -destination 'platform=macOS' test
swift test --package-path Packages/VFS                    # fast package-level tests
swiftformat . && swiftlint --strict
```

The `.xcodeproj` is generated and is not committed. Edit `project.yml` instead.

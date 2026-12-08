# DualPane

A native macOS dual-pane file manager: keyboard-first, fast on huge folders, with local, remote and cloud file systems behind one VFS abstraction.

See [CLAUDE.md](CLAUDE.md) for the architecture rules and [docs/ROADMAP.md](docs/ROADMAP.md) for the milestones.

## Install

1. Download `DualPane-<version>.dmg` (or the `.zip`) from the repository's **Releases** page on GitHub.
2. Open the DMG and drag **DualPane** into **Applications**.
3. First launch: the app is signed ad hoc (no Apple Developer account), so Gatekeeper blocks it. Either
   press **Done**, open **System Settings ▸ Privacy & Security** and click **Open Anyway**, or remove the
   quarantine flag once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/DualPane.app
   ```

**Full Disk Access.** DualPane needs it to browse protected folders. Open System Settings ▸ Privacy & Security ▸
Full Disk Access, switch **DualPane** on (add it with **+** if it isn't listed) and relaunch the app. macOS ties
the grant to the app's code signature, and every ad-hoc build is signed differently, so you may have to grant it
again after each update: remove the old DualPane entry with **−**, then add it again.

**Updates.** *DualPane ▸ Check for Updates…* looks at the latest GitHub release and opens its download page. Nothing is
downloaded or installed automatically; replace the app in Applications yourself.

## Website

The project website (English and Ukrainian) is plain static HTML and CSS in [`site/`](site/). GitHub Pages deploys it to
<https://roman-semak.github.io/FilesHub/>; there is no build step.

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

## Run your own build

```bash
scripts/install-local.sh             # build and put DualPane in /Applications
scripts/install-local.sh --enable    # also rebuild after each commit or merge on main
scripts/install-local.sh --disable
```

A running DualPane is not quit; restart it to use the new build. Automatic builds log to `.build/install-local.log`.
Each ad-hoc build has a new signature, so macOS may ask again for Full Disk Access and saved Keychain passwords.
To avoid that, create a certificate in Keychain Access (Certificate Assistant ▸ Create a Certificate…, Self Signed
Root, type Code Signing, trusted for code signing) and run `git config dualpane.signIdentity "<its name>"`.

## Build a release

```bash
scripts/release.sh
```

It runs `xcodegen generate`, builds the Release configuration with ad-hoc signing and writes
`DualPane-<version>.zip` and `DualPane-<version>.dmg` to `build/release/` (git-ignored), then prints their SHA-256
checksums. The version comes from `CFBundleShortVersionString` (set in `project.yml`). Attach both files to a GitHub
release tagged `v<version>`. For "Check for Updates…" to work, `project.yml` must set the Info.plist key
`DPUpdateRepository` to the repository's `owner/name`.

# 0002. Distribute outside the Mac App Store, without App Sandbox

- Status: Accepted; distribution part amended 2026-12-06 (see "Amendment")
- Date: 2026-12-04

## Context
The App Sandbox limits a file manager to user-selected locations and blocks the arbitrary file
access the product is built around. ForkLift and Marta ship outside the App Store for the same reason.

## Decision
- No App Sandbox entitlement. The app asks the user for **Full Disk Access**.
- Hardened runtime ON (required for notarization).
- Signed with **Developer ID Application**, notarized with `notarytool`, stapled, shipped as a DMG.
- Updates via **Sparkle 2** (EdDSA-signed appcast).

## Current state (M0)
- `project.yml`: empty entitlements, hardened runtime, ad-hoc signing (`CODE_SIGN_IDENTITY = -`) for local and CI builds.
- `UpdaterService` protocol with `NoopUpdater`. Sparkle is not linked yet.

## Planned release pipeline (not implemented: needs the owner's Apple Developer account)
1. A `release.yml` workflow runs on tag `v*`. It imports the Developer ID certificate from repository
   secrets into a temporary keychain.
2. `xcodebuild archive` + `-exportArchive` with `method = developer-id`.
3. `xcrun notarytool submit --wait` (App Store Connect API key from secrets), then `xcrun stapler staple`.
4. Build the DMG, sign the Sparkle update with `sign_update`, and publish the appcast.

Secrets needed: `DEVELOPER_ID_CERT_P12`, `DEVELOPER_ID_CERT_PASSWORD`, `ASC_KEY_ID`, `ASC_ISSUER_ID`,
`ASC_KEY_P8`, `SPARKLE_ED_PRIVATE_KEY`. Never committed. The Sparkle private key stays in the Keychain locally.

## Consequences
- Not in the Mac App Store.
- Every TCC-protected operation must handle "no Full Disk Access" gracefully, with onboarding that explains how to grant it.

## Amendment (2026-12-06): no Apple Developer account
The owner has no Apple Developer account and will not create one. Developer ID signing, notarization and anything that needs a Team ID or provisioning profile (App Groups, File Provider extensions) are therefore off the table.

- **Builds:** ad-hoc signed (`CODE_SIGN_IDENTITY = -`), hardened runtime stays on. `scripts/release.sh` builds a Release `.app` and packs it as a zip and a DMG for GitHub Releases.
- **Gatekeeper:** the first launch needs System Settings ▸ Privacy & Security ▸ Open Anyway (Control-click ▸ Open stopped working in macOS 15), or `xattr -dr com.apple.quarantine /Applications/DualPane.app`. The README explains both.
- **Updates:** Sparkle is dropped. "Check for Updates…" reads the latest GitHub release (public API, no dependency) and opens its page. The user replaces the app by hand.
- **Full Disk Access with ad-hoc signing:** TCC keys its grants to the code signature. Each new build is signed differently, so Full Disk Access may have to be granted again after an update. Onboarding already checks this and explains how.
- **Mount as disk:** a local WebDAV server plus the system `mount_webdav` (ADR 0017) instead of a File Provider extension.
- **Licensing:** the app is free and open source, so there are no license keys.
- The planned `release.yml` with certificates and notarization above is superseded. A tag workflow that runs `scripts/release.sh` and attaches the artifacts can be added later; it needs no secrets.

### Implemented (2026-12-07)
- `scripts/release.sh` builds the ad-hoc signed Release app (signing comes from the build setting `CODE_SIGN_IDENTITY=-`) and writes `DualPane-<version>.zip` and `.dmg` to the git-ignored `build/release/`, with SHA-256 checksums.
- Update check: `UpdateChecker`, `AppVersion` and `GitHubRelease` in `Packages/Features/Sources/Features/Updates` (SemVer comparison, JSON decoding, `GET /repos/<owner>/<repo>/releases/latest`, User-Agent `DualPane-Updater`, 10 s timeout) with tests. `GitHubReleasesUpdater` in `App/Updates` implements `UpdaterService` and shows an alert (up to date, new version with notes and "Open Download Page", or an error). It runs only from the menu item: no polling, no download.
- The repository comes from the Info.plist key `DPUpdateRepository`. Until `project.yml` sets it, the menu item stays disabled.

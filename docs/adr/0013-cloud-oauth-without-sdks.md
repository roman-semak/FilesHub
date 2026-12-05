# 0013. Google Drive and Dropbox through OAuth, without SDKs

- Status: Accepted
- Date: 2026-12-05

## Context
Both services have REST APIs for files. Their SDKs are large, Obj-C-era or iOS-focused, and bring
far more than file access. A desktop app can't keep a client secret, so OAuth must use PKCE.

## Decision
- **Sign-in:** `ASWebAuthenticationSession` with PKCE (RFC 7636).
  - Dropbox redirects to `dualpane://oauth`.
  - Google redirects to its reversed client id (`com.googleusercontent.apps.<id>:/oauth2redirect`), which comes with an iOS/macOS-type client. Google's "Desktop" clients allow only loopback redirects.
  - The session catches the redirect itself, so no `CFBundleURLTypes` entry is needed (amended in M4 step 6).
- **Tokens:** the refresh token lives in the Keychain (ADR 0009); access tokens stay in memory. A 401
  refreshes once and retries; a failed refresh asks the user to sign in again.
- **Client IDs:** `Config/Secrets.xcconfig` (gitignored) is pulled in by `Config/Base.xcconfig` with `#include?`, and from there goes into the Info.plist keys `DualPaneGoogleClientID` and `DualPaneDropboxAppKey`. Without it those cloud kinds are hidden and CI builds stay green. `Config/Secrets.example.xcconfig` shows the format.
- **Dropbox:** a path-based API. `list_folder`/`continue`, upload sessions above 150 MB,
  `Retry-After` on 429.
- **Google Drive:** an id-based API. A path → id cache sits under the VFS paths. Quirks are modelled,
  not hidden:
  - duplicate names in one folder are shown as `name (2)` with a warning;
  - Google Docs are read-only exports (docx/xlsx/pdf);
  - shortcuts are symlinks;
  - delete = Drive trash.

## Consequences
- No SDK dependencies.
- The full `drive` scope is "restricted": publishing needs Google's security assessment. Until then
  only test users can sign in.
- Tests use a stub `URLProtocol`, plus manual runs against real test accounts.

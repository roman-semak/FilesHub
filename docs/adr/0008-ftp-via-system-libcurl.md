# 0008. FTP and FTPS through the system libcurl

- Status: Proposed
- Date: 2026-12-05

## Context
FTP is old and full of server quirks:
- listing formats (MLSD, Unix `ls`, DOS/IIS);
- passive and extended-passive modes;
- explicit (`AUTH TLS`) and implicit TLS;
- TLS session reuse on data connections (vsftpd requires it);
- `REST` for ranges;
- renames that can't overwrite.

Options:
- **The system libcurl** (`/usr/lib/libcurl`, headers in the macOS SDK, 8.x with FTP/FTPS).
  It handles the connection, TLS and session reuse; we only parse listings. No new package.
- **Our own client on SwiftNIO + swift-nio-ssl**: async and consistent with Citadel's NIO, but
  adds BoringSSL, and every quirk becomes ours to handle.
- **Network.framework**: can't switch a plain connection to TLS mid-stream, so no explicit FTPS.

## Decision
Use the **system libcurl** through a small C module map, with no new package dependency.

- One curl easy handle per connection. A pool of a few connections per server keeps listings and
  transfers parallel.
- curl's API blocks, so each connection runs on its own serial `DispatchQueue`. CLAUDE.md allows
  that for wrapping a C API.
- Chunks go to and from Swift through `AsyncThrowingStream` with back-pressure: the curl callbacks
  pause the transfer while our buffer is full.
- **Listing:** `MLSD` when the server advertises it in `FEAT`; otherwise `LIST`, parsed with Unix
  and DOS/IIS parsers. Fixtures from real servers live in the tests.
- **Writes:** `STOR` to `.<name>.<random>.dpart`, then `RNFR`/`RNTO`.
  - Many servers can't rename over an existing file. Then "replace" parks the old file, renames
    in the new one and deletes the parked file.
  - The provider declares this quirk explicitly instead of hiding it.
- **TLS:**
  - Certificates go through system trust.
  - The user may trust a self-signed certificate per server. It is stored by SHA256 fingerprint
    and asked about again if it changes.
- **Capabilities:** read/write, move, delete, makeDirectory; randomAccess only when `REST STREAM`
  works. No watch, no Trash.

## Consequences
- No new dependency. curl's TLS backend on macOS (SecureTransport) is deprecated by Apple but
  still shipped; if it goes, the fallback is the NIO client.
- Bridging a blocking C API to async streams needs careful tests (cancel mid-transfer,
  back-pressure).

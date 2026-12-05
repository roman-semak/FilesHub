# 0008. FTP and FTPS through the system libcurl

- Status: Accepted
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

## Implementation notes (2026-12-05, macOS libcurl 8.7.1 / SecureTransport)
- `CCurl` is a SwiftPM `systemLibrary` target: a module map plus typed C wrappers, because
  `curl_easy_setopt` is variadic and Swift can't call variadic C functions.
- One `DispatchQueue` per connection, with a pool of 4 per server.
  - A bounded `TransferChannel` carries data between curl's blocking callbacks and async Swift, which
    gives back-pressure both ways.
  - Cancellation runs through curl's progress callback.
- Full paths are sent in each command (`FTPMETHOD_NOCWD`); URLs use `%2F` for absolute paths.
- Listing:
  - `MLSD`, falling back to `LIST` in Unix or DOS format, with fixture tests.
  - `stat` uses `MLST`, falling back to listing the parent folder.
  - Read-only requests are retried once after a connection error. Changing commands are not, since
    we can't know whether the server already ran them.
- **TLS trust.** System trust comes first. If that fails, a probe connection reads the certificate
  with verification off. It sends a throwaway user name and **never the real password**. The user then
  sees the SHA-256 fingerprint. Once the user accepts, connections use curl's public-key pin
  (`CURLOPT_PINNEDPUBLICKEY`) instead of system trust. A pin mismatch asks again, as "identity changed".
- Uploads use `STOR` to `.dpart`, then `RNFR`/`RNTO`. If a server refuses to rename over a file, the
  old file is parked first. Times are set with `MFMT` where supported, and the failure is ignored.
- Implicit FTPS (`ftps://`) is implemented but not covered by integration tests: pyftpdlib has no
  implicit TLS.
- **`Bad PASV/EPSV response: 200` — found and fixed (step 7).** A reply left unread on a pooled
  control connection shifted every later reply by one: the next request read a stale `226` as the
  answer to `TYPE A`, then `TYPE`'s `200` as the answer to `EPSV`. Sources of unread replies:
  - range reads that end before the file does: curl sends `ABOR`, and servers answer with two or
    three replies depending on timing. Such requests now set `CURLOPT_FORBID_REUSE`;
  - transfers we stopped or that broke (cancel, write error, reset, timeout). After any failure
    other than a refused command (`FTPFailure.leavesConnectionInSync`), the next request on that
    handle uses `CURLOPT_FRESH_CONNECT`, and `CURLOPT_MAXCONNECTS = 1` closes the old connection.

  A weird PASV/server reply is reported as "connection lost": idempotent requests retry once on a
  fresh connection, others go to the user's "Try Again". Covered by `FTPStressTests` (40 mixed
  operations over one provider's 4-connection pool; range read + listing on a single connection,
  25 times; plain and TLS).
- **Test-server limit:** with dozens of providers at once, pyftpdlib on loopback mixes up passive
  data connections (e.g. `226` arrives without its `150`). All FTP suites therefore run serialized
  under `FTPServerSuite`. `DUALPANE_FTP_DEBUG=1 servers.sh start` logs every command and reply.

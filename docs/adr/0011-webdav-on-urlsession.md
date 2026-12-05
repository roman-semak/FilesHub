# 0011. WebDAV on URLSession

- Status: Accepted
- Date: 2026-12-05

## Context
WebDAV is HTTP plus a few verbs: `PROPFIND`, `MKCOL`, `MOVE`, `COPY`, `DELETE`, `PUT`, `GET` with
`Range`. Servers differ in XML namespaces, href encoding (absolute URL vs path, percent-encoding),
and `Overwrite` handling. No maintained Swift 6 WebDAV library exists.

## Decision
Implement `WebDAVProvider` on **URLSession** with `XMLParser`, with no new dependency.

- `PROPFIND` with Depth 1 for listings and Depth 0 for stat. The parser is namespace-aware and is
  tested on Apache mod_dav, nginx, Nextcloud and wsgidav fixtures.
- Uploads: `PUT` to `.<name>.<id>.dpart`, then `MOVE` with `Overwrite: T` (or `F` when not
  overwriting). On failure the temp file is deleted.
- Auth: Basic and Digest through `URLCredential`, with the password from the Keychain. A 401 asks
  again through `AuthPrompter`.
- HTTPS trust: system trust, else the user's decision is stored in `TrustedCertificateStore` (the
  same store as FTPS), checked in the URLSession delegate.

## Consequences
- No new dependency; all quirks are ours, covered by fixtures.
- The integration server is `wsgidav` (http and https) from the test venv.

# 0010. S3 and compatible stores through Soto

- Status: Accepted
- Date: 2026-12-05

## Context
S3 (and B2, R2, MinIO, Wasabi through the same API) needs:
- SigV4 signing;
- paginated listings with a delimiter;
- multipart uploads (parts ≥ 5 MB, abort on failure);
- server-side copy;
- custom endpoints with path-style addressing.

S3 has no folders. A "folder" is a key prefix, sometimes with an empty `name/` marker object.

Options:
- **Soto** (`soto`, product `SotoS3`): maintained, Swift-concurrency native, SigV4 and retries built in.
  It is on CLAUDE.md's dependency list.
- Our own SigV4 on URLSession: no dependency, but every S3 quirk (encoding rules, XML errors,
  multipart edge cases) becomes ours to handle.

## Decision
Use **SotoS3**, pinned to an exact version, through `S3Provider` in Providers.

- Root: the bucket list. A profile with a bucket starts in that bucket.
- Folders: common prefixes from `ListObjectsV2` (delimiter `/`). `makeDirectory` writes an empty
  `name/` marker so empty folders stay visible.
- `write`: a single `PutObject` up to 8 MB, otherwise a multipart upload with 8 MB parts. Cancel or
  failure → `AbortMultipartUpload`, so no orphan parts are billed. S3 writes are atomic per object,
  so no `.dpart` is needed.
- `move` = server-side copy + delete. It is **not atomic**. `ProviderCapabilities` says so, and a
  failure between the two leaves both copies, which is reported, never hidden.
- Server-side copy is exposed as `.nativeCopy` (ADR 0006).
- Access key id and secret live in the Keychain (ADR 0009); the profile keeps endpoint, region,
  bucket and path-style.

## Consequences
- A new package dependency: Soto plus its transitive dependencies (AsyncHTTPClient, swift-nio,
  which we already have through Citadel).
- Integration tests run against `moto` in server mode from the test venv. It is close to AWS but not
  equal, so the edge cases get a manual run against real R2 or MinIO before M4 is ticked.

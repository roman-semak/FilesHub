# 0019. File systems provided by JavaScript plugins

- Status: Accepted
- Date: 2026-12-13
- Amends: [0016](0016-plugins-on-javascriptcore.md) (lifts "file system providers written in JS" and
  "network" from its out-of-scope list, under the rules below)

## Context
ADR 0016 deliberately left JS providers out: plugins had no network, no asynchronous work and no
access to files. Users want to add services DualPane doesn't support (a company file API, a small
cloud) without a new Swift provider. That needs network access, which is the part that can leak
files and passwords, and asynchronous calls, which the 0016 runtime (synchronous, 2 s watchdog) did
not have. Data safety (CLAUDE.md priority #1) must not depend on the plugin being correct.

## Decision
A plugin may declare **file systems** in `manifest.json` and implement them in `main.js`. Each one is
a sidebar location; opening it gives a pane a `JSFileSystemProvider`, a normal `FileSystemProvider`,
so browsing, copy, move, delete, conflicts, progress and cancellation all go through the operation
engine as for any other provider. No new dependency: JavaScriptCore, URLSession, CryptoKit,
Security. `Plugins` now also depends on `Connections` (Keychain), which depends only on `Core`.

```json
{ "id": "example-provider", "name": "Example Files", "version": "1.0.0", "apiVersion": 1,
  "permissions": ["network"],
  "hosts": ["files.example.com"],
  "secrets": [{ "id": "token", "title": "API Token", "hosts": ["files.example.com"] }],
  "providers": [{ "id": "files", "title": "Example Files" }] }
```

A plugin with providers may have no commands. API reference: `docs/plugins/provider-api.md`;
example: `docs/plugins/example-provider`.

### Network: HTTPS to declared hosts only
- `dualpane.fetch(url, { method, headers, body, redirect })` exists only with the `network`
  permission, which requires a non-empty `hosts` list (and `hosts` requires the permission).
- Entries are exact `host` or `host:port` (default 443): DNS names or IPv4, no wildcards, no IPv6,
  no trailing dot. `localhost` or an IP address works only if listed literally, and still only
  over HTTPS.
- The check (`PluginNetworkPolicy`) runs in Swift on the first URL **and on every redirect**:
  scheme must be `https`, no user name or password in the URL, host and port must match an entry.
  Redirects are not followed by URLSession (the delegate refuses them); `PluginFetcher` follows at
  most 5 itself after checking each target (303, and 301/302 after POST, continue as GET).
- `URLSessionPluginTransport`: ephemeral session with no cookie store, no credential store, no
  cache, TLS 1.2+, the system's normal trust evaluation (no exceptions), login challenges declined.
  `Set-Cookie` is removed before the script sees a response.
- Bounded: 16 MiB per response (stopped while downloading) and per request body, 8 requests in
  flight per plugin, 60 s per request including redirects. Method, header names and values are
  checked (no `Host`, `Cookie`, `Content-Length`, proxy or hop-by-hop headers; no line breaks).
- A request is only allowed while DualPane is waiting for one of the plugin's file system calls
  (not at load time, not from commands, not after the call ended).
- The user sees the host list before turning the plugin on (Settings ▸ Plugins) and approves
  exactly that list (`plugins.approvedHosts` in `UserDefaults`). If an update changes it, the plugin
  doesn't run until the user reviews it again.

### Secrets: never in JavaScript
- Declared secrets are entered in Settings ▸ Plugins and saved with `SecretStore` (the Keychain):
  kind `plugin-secret`, account `<uuid>/plugin-secret` with the UUID derived from plugin id and
  secret id (SHA-256), so a plugin's vault only ever reaches its own declared secrets. Nothing is
  written to `UserDefaults`, disk or logs.
- The script never receives a value. It writes `{{secret:<id>}}` in a header value or a text body;
  `PluginFetcher` fills it in per hop and only if that hop's host is in the secret's own `hosts`
  (a subset of the plugin's hosts). Otherwise the request fails; a redirect to another host fails
  rather than dropping or forwarding the secret. Placeholders in URLs are refused (URLs end up in
  logs and redirects). Undeclared or malformed placeholders are refused.
- Error messages name hosts and secret ids at most; no URL, header, body or secret is logged.

### Asynchronous calls inside the 0016 runtime
- The one-actor-per-plugin, one-serial-queue, one-`JSContext` rule stays. A file system call
  (`PluginRuntime.callProvider`) enters JavaScript once under the CPU watchdog, then suspends
  (releasing the actor) until the script's promise settles. Each delivered request result is
  another short, watchdog-limited entry; JavaScriptCore runs promise callbacks before the entry
  returns, so a busy loop in a `.then` is stopped too. A termination inside a promise callback
  stays pending in JavaScriptCore and would kill the next entry; one throwaway entry absorbs it.
- Requests are tagged with the call that was running when they started; the tag follows promise
  chains because results are delivered with that call marked current. A call ends when its
  promise settles, after `callTimeout` (120 s), when the caller's task is cancelled, or when the
  plugin is turned off; its requests are then cancelled and later ones from the same chains are
  refused. Ending is idempotent; a call reports success only if the promise fulfilled.
- Results are copied out of JavaScript into a `Sendable` `PluginValue` with bounds on depth, nodes
  and bytes, without running script-defined `Object.keys`.

### The provider: validate everything, guarantee what the host can
- Required: `list(path, cursor)`, `stat(path)`, `read(path, offset, length)`. Optional, with the
  matching capability: `openWrite`/`writeChunk`/`commitWrite`/`abortWrite` (all four or the plugin
  fails to load) → `.write`; `makeDirectory`; `move`; `delete`. `.randomAccess` always (reads are
  ranged). No `.trash`, `.nativeCopy` or `.watch`.
- Listings are paged by the script's cursor and streamed page by page; reads are requested in
  1 MiB chunks; writes are passed on in ≤ 1 MiB chunks. Nothing is loaded whole.
- Everything returned is validated: names (no `/`, `.`, `..`, empty, control characters, > 1024
  bytes), kinds, sizes (whole, ≥ 0), dates (milliseconds or ISO 8601), permissions, duplicate
  names (the listing fails: an ambiguous name would make operations ambiguous), page and listing
  size (10 000 / 200 000 entries), reads longer than asked. Errors with a `code` (`notFound`,
  `alreadyExists`, …) map to `VFSError`; anything else is a failure with the message attached.
- Before changing calls the host checks what it can itself: no write over an existing file without
  `overwrite`, no write onto a folder, no move onto an existing item or into itself, no folder over
  an existing item or in a missing parent, no non-recursive delete of a non-empty folder, never
  delete the root.
- **Writes are upload sessions**: nothing may appear under the real name before `commitWrite`
  (temporary name + rename, multipart upload…); `abortWrite` must discard the data. The engine's
  `.dpart` + rename guarantee is thus the plugin's obligation; the shared contract suite
  (`uncommittedWriteIsInvisible`, `abortedWriteLeavesNothingBehind`, overwrite cases) checks it for
  the example. A failed commit is followed by `abortWrite`; aborting runs in its own task so a
  cancelled operation still cleans up. A plugin that can't make writes invisible must leave the
  write functions out (read-only).
- No Trash: "Move to Trash" on a plugin location is refused (as on other Trash-less providers), and
  `delete` is only reached through the explicit, confirmed permanent delete.
- Provider ids are `plugin:<pluginId>/<providerId>`; they contain no host, user or secret.

### Tests
`JSProviderContractTests` runs the shared contract (all cases except Trash and native copy, which
are skipped as unsupported) against the example plugin on `FakeFilesAPI`, a fake HTTP layer backed
by `InMemoryProvider`. Further tests cover the manifest rules, the allow-list and every-redirect
checks, secret scoping and placement, size limits, request and call timeouts, cancellation, the
watchdog in promise callbacks, validation of bad results, host approval and re-approval, and
copies through `FileOperationQueue` failing or cancelled mid-way (no partial files, uploads aborted).
No test touches the real network.

## Out of scope
- Watching, Trash, server-side copy, resumable transfers, OAuth sign-in flows (a plugin can use a
  token the user pastes), several accounts per plugin location (one set of secrets per plugin).
- Process isolation and memory limits per context (as in 0016).
- Pinning certificates per plugin, IPv6 literals, wildcard hosts.

## Consequences
- What a plugin can reach is visible and approved; a malicious plugin can still send the user's
  files and its own secrets to the hosts the user approved, so approval is a real decision and the
  dialog says so.
- A plugin whose server echoes request headers back could read its own secret; it still can't send
  it anywhere the user didn't approve for that secret.
- DNS is trusted as for every other provider; HTTPS certificate checks prevent a rebound name from
  passing as the declared host.
- Data safety for writes depends on the plugin honouring the upload-session contract. The host
  enforces what it can observe; the contract suite is the tool to check a plugin.

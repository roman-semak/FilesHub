# Writing a file system plugin

A DualPane plugin can provide a file system: a location in the sidebar (and "Open …" in the ⌘K
palette) that opens in a pane like a server. Browsing, copying, moving and deleting then work as
everywhere else in DualPane: progress, conflict questions and cancellation come from DualPane's
operation engine, not from your script. Background and security model: [ADR 0019](../adr/0019-javascript-file-system-providers.md).
Command plugins are described in [ADR 0016](../adr/0016-plugins-on-javascriptcore.md) and
[`example/`](example).

A complete, tested example is in [`example-provider/`](example-provider): it runs DualPane's provider
contract suite in the tests.

## Install
Put the folder in `~/Library/Application Support/DualPane/Plugins/<id>/` (the folder name must equal
the plugin id), then Settings ▸ Plugins ▸ Reload. Turning the plugin on shows the hosts it may reach;
you approve that exact list. If an update changes the list, the plugin stops until you review it.
Enter its secrets in the same row; they are saved in the Keychain.

## manifest.json

```json
{
  "id": "example-provider",
  "name": "Example Files",
  "version": "1.0.0",
  "apiVersion": 1,
  "permissions": ["network"],
  "hosts": ["files.example.com", "uploads.example.com:8443"],
  "secrets": [{ "id": "token", "title": "API Token", "hosts": ["files.example.com"] }],
  "providers": [{ "id": "files", "title": "Example Files" }]
}
```

| Key | Rules |
| --- | --- |
| `providers` | Up to 8. `id`: letters, digits, `-`, `_`. `title`: shown in the sidebar. |
| `permissions` | `"network"` to use `dualpane.fetch` (and `"operations"` for commands, see ADR 0016). |
| `hosts` | Required with `network`, not allowed without it. Up to 16 exact `host` or `host:port` entries (port 443 if left out). No wildcards, schemes, paths, IPv6 or trailing dots. `localhost` or an IP address only if written literally. |
| `secrets` | Up to 8. `hosts` must be a non-empty subset of the plugin's `hosts`: the secret is only ever sent there. |
| `commands` | Optional when the plugin has providers. |

## Registering a file system

```js
dualpane.registerProvider("files", {
  list: async function (path, cursor) { ... },             // required
  stat: async function (path) { ... },                     // required
  read: async function (path, offset, length) { ... },     // required
  openWrite: async function (path, options) { ... },       // optional: all four, or none
  writeChunk: async function (token, bytes, offset) { ... },
  commitWrite: async function (token) { ... },
  abortWrite: async function (token) { ... },
  makeDirectory: async function (path) { ... },            // optional
  move: async function (from, to) { ... },                 // optional
  delete: async function (path, recursive) { ... }         // optional
});
```

Every function may return a value or a promise. Paths are absolute (`/`, `/Docs/a.txt`). What
DualPane offers in a pane follows what you implement: without the write functions the location is
read-only, without `delete` nothing can be deleted there, and so on. There is no Trash: "Move to
Trash" is refused on plugin locations and `delete` is only called after the user confirmed a
permanent delete.

### Entries

`list` and `stat` describe items as:

```js
{ name: "a.txt",               // list only; no "/", ".", "..", control characters, ≤ 1024 bytes
  kind: "file",                // "file" | "directory" | "symlink" | "other"
  size: 1234,                  // optional, whole bytes; ignored for directories
  modified: 1700000000000,     // optional: milliseconds since 1970, or an ISO 8601 string
  created: null,               // optional, same
  permissions: 0o644,          // optional POSIX bits
  hidden: false,               // optional (default: name starts with ".")
  symlinkTarget: "../x" }      // optional, symlinks only
```

- `list(path, cursor)` returns an array, or `{ items: [...], cursor: "next" }` to be called again with
  that cursor (`cursor` is `null` on the first call). At most 10 000 entries per page and 200 000 per
  folder. Two entries with the same name fail the listing. A path that is a file should throw
  `notADirectory`, a missing one `notFound`.
- `stat(path)` returns one entry (`name` is ignored), or `null` / a `notFound` error when nothing is
  there. `stat("/")` must be a directory.

Anything that doesn't follow these rules fails the call with "returned invalid data".

### Reading
`read(path, offset, length)` returns a `Uint8Array` (or `ArrayBuffer`) of at most `length` bytes
starting at `offset`. Fewer bytes, or none, means the end of the file. DualPane asks for 1 MiB at a
time; a file is never requested whole.

### Writing: upload sessions
`openWrite(path, { overwrite, expectedSize, modified })` starts an upload and returns a string token.
`writeChunk(token, bytes, offset)` appends (chunks of at most 1 MiB, in order). `commitWrite(token)`
publishes the file; `abortWrite(token)` throws everything away.

**Nothing may be visible under `path` before `commitWrite` succeeds**, and an aborted upload must
leave nothing behind: upload to a temporary name and rename, or use the service's multipart or
upload-session API. This is how DualPane guarantees that a cancelled or failed copy never leaves a
half-written file. If your service can't do that, leave the write functions out.

DualPane checks before `openWrite` that nothing is at `path` (unless `overwrite`) and that it isn't a
folder; after a failed `commitWrite` it calls `abortWrite`. `abortWrite` may be called for a token
that is already gone; treat that as success.

### Changing
- `makeDirectory(path)`: DualPane has checked that nothing is at `path` and the parent is a folder.
- `move(from, to)`: `from` exists, `to` doesn't and isn't inside `from`.
- `delete(path, recursive)`: permanent. Without `recursive`, DualPane has checked the folder is empty.

Your server may still refuse (someone else changed it meanwhile): throw the matching error.

### Errors
Throw (or reject with) `dualpane.error(code, message)`. These codes become DualPane's own errors:
`notFound`, `alreadyExists`, `notADirectory`, `isADirectory`, `directoryNotEmpty`,
`permissionDenied`, `unsupported`. Any other error fails the operation with your message. A call
that throws, rejects, never settles (120 s limit) or uses the CPU for more than 2 s at a time fails;
it is never treated as success.

## Network: dualpane.fetch

```js
var response = await dualpane.fetch("https://files.example.com/v1/list?path=%2F", {
  method: "GET",                                  // GET, HEAD, POST, PUT, PATCH, DELETE
  headers: { Authorization: "Bearer {{secret:token}}" },
  body: undefined,                                // a string or a Uint8Array
  redirect: "follow"                              // or "manual" to get 3xx responses back
});
response.status;   // 200
response.ok;       // status is 2xx
response.url;      // the final URL
response.headers;  // { "content-type": "…" }, names lowercased, no set-cookie
response.bytes;    // Uint8Array
response.text();   // UTF-8 text (throws if it isn't)
response.json();   // parsed JSON
```

- Only `https` URLs to your manifest's `hosts`, checked again on every redirect (at most 5). No user
  name or password in URLs. A refused request rejects with an error whose `code` is `notAllowed`.
- No cookies, no saved passwords, no cache. You can't set `Host`, `Cookie`, `Content-Length`,
  `Connection` or proxy headers.
- Responses and request bodies up to 16 MiB; up to 8 requests at a time; 60 s per request.
- Requests are only possible while DualPane is waiting for one of your file system functions: not
  when `main.js` loads, not from commands, and not after the call ended (a timed-out or cancelled
  call cancels its requests).
- Error codes: `notAllowed`, `invalidRequest`, `tooLarge`, `secretMissing`, `unavailable`,
  `timedOut`, `cancelled`, `network`. An HTTP error status is not a rejection: check `status`.

### Secrets
Your script never sees a secret. Write `{{secret:<id>}}` in a header value or a text body and
DualPane fills it in, only for requests to that secret's own `hosts`; a request (or redirect) that
would carry it anywhere else fails. Secrets can't be used in URLs. If the user hasn't entered the
secret, the request fails with `secretMissing` and the message tells them where to enter it.

## Helpers
- `dualpane.encodeText(string)` → `Uint8Array` (UTF-8); `dualpane.decodeText(bytes)` → string.
- `dualpane.toBase64(bytes or string)` → string; `dualpane.fromBase64(string)` → `Uint8Array`.
- `dualpane.error(code, message)` → an `Error` with `code`.
- `console.log(…)` writes to the system log, marked private.

There are no timers, no `require`, no file access and no other way out of the script.

## Testing your plugin
The repository's `Packages/Plugins/Tests/PluginsTests/Providers` show how the example plugin is run
against DualPane's shared provider contract with a fake HTTP server (`FakeFilesAPI`). Copy that setup
for your own API to check listing, ranged reads, invisible uploads, overwrite rules and moves.

# 0016. Plugins on JavaScriptCore

- Status: Accepted; amended 2026-12-13 by [0019](0019-javascript-file-system-providers.md) (JS providers, network)
- Date: 2026-12-06

## Context
M7 asks for a plugin system: user-installed code that adds commands (palette and keymap), reads
the panes' paths and selection, runs file operations and shows messages. It runs code the user
downloaded, so it must not be able to damage files behind the operation engine's back, reach the
network, or hang the app.

Options:
- **JavaScriptCore** (system framework): a sandboxed-by-default JS engine with no file, network,
  timer or module APIs unless the host adds them. No new dependency.
- **Lua / Wasm runtimes**: a new third-party dependency; less familiar to plugin authors.
- **Out-of-process plugins (XPC helpers)**: strongest isolation, but a new target, signing and
  much more machinery. Not worth it before there is a plugin ecosystem.

## Decision
A new package **`Packages/Plugins`** (depends on Core, VFS, Operations; UI depends on it, the app
wires it). It uses the system **JavaScriptCore**; no third-party dependency.

**Plugins on disk.** `~/Library/Application Support/DualPane/Plugins/<id>/` with `manifest.json`
and `main.js` (`PluginDirectory`, injectable folder; tests use temp folders):

```json
{ "id": "example", "name": "Example", "version": "1.0.0", "apiVersion": 1,
  "description": "optional",
  "commands": [{ "id": "showSelection", "title": "Show Selected Names", "shortcut": "ctrl+opt+i" }],
  "permissions": ["operations"] }
```

Plugin ids are `a-z0-9-_` and must equal the folder name; command ids are letters, digits, `-`,
`_`. No dots, so `plugin.<pluginId>.<commandId>` (the palette and keymap id) splits back
unambiguously. `apiVersion` above the supported one, unknown permissions, duplicate ids, a missing
or oversized file (64 KiB manifest, 1 MiB script) skip the plugin with a reported `PluginIssue`;
the others still load.

**Disabled by default.** The enabled set is `plugins.enabled` in `UserDefaults` (injectable). A
disabled plugin's script is never evaluated. Settings ▸ Plugins lists plugins with an Enabled
switch, their commands, permissions and errors, skipped folders, Reveal Plugins Folder and Reload.

**Runtime.** Each enabled plugin gets a `PluginRuntime` actor that owns its own `JSVirtualMachine`
and `JSContext`. A `JSContext` must not be used from two threads at once, and the callbacks JS
makes into Swift run on the thread that runs the script; the actor serializes all use. Its
executor is a private `DispatchSerialQueue`, because a script call blocks its thread until it
returns, and that must not occupy a Swift Concurrency pool thread or the main thread.

**Time limit.** Every entry into JS (loading `main.js`, each command) is limited (2 s CPU time by
default) with JavaScriptCore's watchdog `JSContextGroupSetExecutionTimeLimit`. That function is
exported by JavaScriptCore on all supported macOS versions but declared only in a private header,
so it is resolved with `dlsym` at run time: if it ever disappears, plugins refuse to run
(`timeLimitUnavailable`) rather than run unbounded or break the app's launch. The watchdog throws an
uncatchable termination into the script; the runtime reports `PluginError.timedOut` and stays usable.

**Errors.** JS exceptions (including syntax errors at load) become `PluginError.javaScript(message,
line)`. API misuse (missing permission, bad arguments, operations outside a command) becomes a typed
error and fails the call even if the script catches the JS exception.

**API** (`dualpane` global, `apiVersion` 1):
- `registerCommand(id, fn)` — only ids the manifest declares (others fail the load).
- `context` / the handler's argument — frozen `{ activePane: {path}, otherPane: {path}, selection: [paths] }`,
  a snapshot taken when the command was invoked.
- `showMessage(text)` — shown as an alert after the call (5 per call, 2000 characters each).
- `copy(items, folder?)`, `move(items, folder?)` — active pane → other pane (its folder by default);
  `trash(items)`, `mkdir(path)`, `rename(path, newName)` — in the active pane. Relative paths
  resolve against the active pane (items) or the other pane (destinations). They need the
  `operations` permission and return a plain description object.
- `console.log` and friends — to the unified log, marked private.

There is no `delete`, no file reading, no network, no timers, no `require` / module loading:
JavaScriptCore has none of these on its own and the API adds none. (`eval` exists but can only
evaluate strings the plugin already has.)

**Operations go through the engine.** API calls only *record* `PluginAction`s. After the command
returns successfully, `PluginOperationPlanner` validates all of them (paths, names, Trash support;
one bad action means none run) and turns them into `OperationRequest`s, which the window runs one
after the other through `OperationHistory` → `OperationsCenter` → `FileOperationQueue`: progress,
conflicts asked through the normal resolver (policy `.ask`), the `.dpart` + rename guarantees and
Undo all apply. Trash on a provider without a Trash is refused, never turned into a delete. A call
that throws or times out submits nothing.

**Keymap and palette.** `KeymapCommand` gains `.plugin(PluginCommandID)`. `KeymapStore` keeps
enabled plugins' commands as extra commands after the built-in ones (built-ins win a shared
shortcut; Settings shows the clash) with the manifest shortcut as default (unparsable or reserved
shortcuts dropped). `keymap.json` keeps `plugin.*` entries even while the plugin is disabled.
The palette lists enabled plugins' commands with the plugin name as subtitle. Plugin commands have
no menu items; their keys are handled by the pane like Tab and the arrows.

## Out of scope
- File system providers written in JS (no VFS access from plugins).
- Reading file contents or listing folders, network, timers, async work after the command returns.
- Memory limits per context (a plugin can still allocate a lot), and process isolation.
- A plugin gallery, signing or updates.

## Consequences
- No new dependency; JavaScriptCore ships with macOS.
- The watchdog is private SPI: covered by a test (an infinite loop must stop); if it breaks,
  plugins stop running instead of hanging the app.
- Plugins can only do what the user could do with F5 / F6 / F7 / ⌘⌫ / rename in the same panes, with
  the same confirmations and Undo.
- Each enabled plugin costs one JS VM and one dispatch queue; fine for a handful of plugins.

## Amendment (2026-12-13): JavaScript file system providers
[ADR 0019](0019-javascript-file-system-providers.md) lifts two items from "Out of scope": plugins may
provide file systems (`providers` in the manifest, `dualpane.registerProvider`) and, with the new
`network` permission, send HTTPS requests with `dualpane.fetch`, only to the hosts their manifest
lists and the user approves. Secrets stay in the Keychain and never reach the script. Calls into a
provider are asynchronous but keep this ADR's runtime rules: one actor, one serial queue and one
`JSContext` per plugin, and the CPU watchdog on every entry into JavaScript. Commands are unchanged:
they still have no network, no file reading and only request operations.

# M7 Extensibility & polish — plan

The goal is to make DualPane configurable and extensible, and to finish what a first public build
needs. Logic lives in packages (`Features`, `UI`, and a new `Plugins` package for step D); the app
target only wires things together.

The work runs in two waves of worktree agents. Steps in one wave touch different files; the second
wave builds on the first: plugin commands join the keymap and palette, and the localization audit
covers every string added before it.

## Steps

| # | Step | Packages | Tests |
|---|---|---|---|
| A ✅ | **Themes.** A `Theme` model (pane colors for text, selection, cursor row, marked items, hidden items, Git states, row stripes; pane font and size; row density) with built-in Light, Dark and "Follow system", plus user themes as JSON files in `~/Library/Application Support/DualPane/Themes`. A Settings ▸ Appearance tab to pick, duplicate and edit a theme with a live preview. Panes and path bars read the theme through the environment / a `ThemeStore`, and changes apply without a restart. Invalid theme files are reported and skipped, never crash. | Features/Themes, UI | decode/encode, defaults for missing keys, invalid files, contrast fallback, store reload |
| B ✅ | **Keymap editor and file-based config.** A `Keymap` that maps command ids (`PaneCommand` / `WindowCommand`) to shortcuts, with the Total Commander defaults as the base layer and user overrides in `~/Library/Application Support/DualPane/keymap.json`. Conflict detection (same shortcut twice, system shortcuts like ⌘Q). Settings ▸ Keyboard tab: searchable list of commands, record a shortcut, reset one or all. Menus, the pane key handling and the palette all read the keymap, so the menu items come from the command registry (the M6 follow-up). | UI (Palette, Window, Pane), Features | defaults equal today's shortcuts, overrides, conflicts, round-trip, menus and palette agree |
| C ✅ | **Onboarding.** A first-launch window: what DualPane is, Full Disk Access (why, how to grant it, check the state, open System Settings), default keymap choice (Total Commander or Finder-like), theme, and a short tour of the core keys. Reopen it from Help. Shown once per major version. | UI/Onboarding, App | state machine, "shown once" flag, FDA check stubbed |
| D ✅ | **Plugin system (JavaScriptCore).** Plugins are folders with `manifest.json` + `main.js` in `~/Library/Application Support/DualPane/Plugins`. A plugin can add commands (palette and keymap), read the selection and paths, run file operations through the operation engine (never direct writes), and show messages. Each plugin runs in its own `JSContext` on its own actor, with a time limit per call and no network or file access beyond the API. Plugins are disabled until the user enables them. ADR 0016. Providers written in JS are out of scope for M7. | Plugins (new), UI, App | manifest parsing, API surface, time limit, errors from JS, disabled by default, operations go through the engine |
| E ✅ | **en/uk localization audit.** Every user-visible string goes through `String(localized:)`; every catalog has `uk` for every key, with no stale keys; plurals use string catalog variations; a test or script fails CI on a missing `uk` translation. | all | catalog completeness check |
| F ✅ | **Mount remote as disk (local WebDAV + `mount_webdav`).** No Apple Developer account, so no File Provider extension. Instead, a WebDAV server bound to 127.0.0.1 serves any provider, and the system `mount_webdav` mounts it in Finder (ADR 0017). | Mount (new), UI, App | HTTP parser limits, PROPFIND XML/escaping, ranges, streamed/aborted PUT, MOVE/COPY/DELETE/MKCOL, auth, loopback end-to-end, mount service with a fake mounter |
| G ✅ | **Licensing.** Dropped: the app is free and open source (ADR 0002 amendment). | — | — |

Wave 1: A, B and C in parallel. Wave 2: D and E. F and G wait for Roman.

Step F notes:
- **Package** `Packages/Mount` (Core, VFS; Network.framework + NetFS; UI and the app depend on it;
  added to `project.yml` packages, app dependencies and the test scheme). ADR 0017. CI's package
  matrix in `.github/workflows/ci.yml` needs `Mount` added (not edited here).
- **Server**: `WebDAVServer` (actor, `NWListener` on 127.0.0.1, random port, loopback peers only,
  `Host` check, ≤ 32 connections) → `HTTPSession` per connection (keep-alive, `100-continue`,
  drains or closes after early errors) → `DAVHandler` (network-free). HTTP limits in `HTTPLimits`.
- **Data safety**: `PUT` streams into the provider writer and commits only on a complete body;
  replacing in `MOVE`/`COPY` goes through a `.dpbak` backup that is restored on failure. Finder's
  `._*` / `.DS_Store` stay in an in-memory overlay and never reach the remote.
- **Credentials**: random per mount, memory only, passed to `NetFSMountURLAsync` as values (not in
  the URL, argv, a file, the Keychain or a log); Digest + Basic offered.
- **Lifecycle**: `MountService` (actor) + `MountsModel` (UI, one per app). Unmount on Finder's
  Eject (pruned), on server disconnect (forced, first) and on quit (`AppDelegate`, forced).
- **UI**: `WindowCommand.mountInFinder` / `.unmountFromFinder` (palette, keymap, File menu, no
  default keys), sidebar section "Mounted in Finder" (Show in Finder / Unmount), failures as alerts.
- **Tests**: `MountTests` (57: parser limits and malformed input, chunked bodies, ranges, PROPFIND
  Depth 0/1 and escaping of spaces/Unicode/`&`/`%`, percent-encoding round trip, GET/HEAD, streamed
  and aborted PUT, MOVE/COPY/DELETE/MKCOL incl. failure mid-replace and read-only providers, locks,
  PROPPATCH, Basic/Digest/foreign host rejection, URLSession end-to-end over loopback, mount service
  with a fake mounter); `MountUITests` (4) for the commands and sidebar actions.
- **Not verified**: no real `mount_webdav`/NetFS mount was performed (by design, no system mounts in
  tests), so Finder's behaviour against the server (Digest handshake, LOCK flow, `._` files, copy of
  big files, Eject detection, unmount on quit) and the sidebar section on screen are unchecked.
- **Manual check** (Roman): connect to an SFTP server, open a folder, ⌘K ▸ "Mount in Finder".
  Finder should open `/Volumes/<folder>`. Then: open and edit a text file, save; copy a 1 GB file in
  and out; create/rename/delete a folder; check the remote has no `._*` or `.DS_Store`; `mount | grep
  127.0.0.1` shows the volume and `ps aux | grep webdav` shows no password; Eject in Finder removes it
  from the sidebar; "Unmount from Finder" with a file open shows the "in use" alert; quit DualPane
  with a mount and check it is gone from `/Volumes`.

Step D notes:
- **Package** `Packages/Plugins` (Core, VFS, Operations; UI and the app depend on it; added to
  `project.yml` packages, app dependencies and the test scheme). ADR 0016. Sample plugin:
  `docs/plugins/example` (a test loads and runs it in place).
- **Manifest** (`PluginManifest`, `PluginDirectory`): `<id>/manifest.json` + `main.js` in
  `~/Library/Application Support/DualPane/Plugins` (injectable). id `a-z0-9-_` = folder name,
  command ids without dots, `apiVersion` 1, permissions `["operations"]`; invalid folders are
  `PluginIssue`s, shown in Settings and skipped.
- **Runtime** (`PluginRuntime` actor on its own `DispatchSerialQueue` executor, one `JSVirtualMachine`
  per plugin): per-call CPU limit (2 s) via `JSContextGroupSetExecutionTimeLimit` resolved with
  `dlsym` (private SPI; missing → `timeLimitUnavailable`, plugins don't run). JS exceptions →
  `PluginError.javaScript(message, line)`; API misuse is a typed error even if the script catches it.
- **API**: `dualpane.registerCommand`, frozen `context`, `showMessage`, `copy`/`move` (active → other
  pane), `trash`/`mkdir`/`rename` (active pane), `console.*` → unified log. Calls only record
  `PluginAction`s; after a successful call `PluginOperationPlanner` validates all of them and the
  window runs them in order through `OperationHistory` (conflicts via the resolver, Trash only,
  Undo). A failing or timed-out call submits nothing.
- **Enablement**: `plugins.enabled` (`UserDefaults`, injectable); off by default, a disabled
  plugin's script is never evaluated. `PluginManager` (`@MainActor @Observable`, one per app):
  plugins, issues, per-plugin errors, `reload()`, `setEnabled`, `run`.
- **Keymap / palette**: `KeymapCommand.plugin(PluginCommandID)` (`plugin.<pluginId>.<commandId>`);
  `KeymapStore.follow(_:)` adds enabled plugins' commands after the built-ins with the manifest
  shortcut (reserved/unparsable dropped); `keymap.json` keeps `plugin.*` entries while a plugin is
  off (`Keymap.isExtensionCommand`). Settings ▸ Keyboard shows a "Plugins" section; the palette
  lists them with the plugin name as subtitle. No menu items: the pane handles their keys.
- **UI**: Settings ▸ Plugins (Enabled switch per plugin with a VoiceOver label, commands,
  permissions, errors, skipped folders, Reveal Plugins Folder, Reload); messages and failures are
  window alerts (`pluginAlerts`).
- Not verified by hand: the Settings tab, alerts and plugin key bindings in the running app
  (model and window tests only). CI's package matrix in `.github/workflows/ci.yml` needs `Plugins`
  added (not edited here).

Step B notes:
- **Model** (`Features/Keymap`, no AppKit): `KeyShortcut` (hardware key code + ⌃⌥⇧⌘, equal by
  code and modifiers; `"shift+cmd+n"` spelling), `KeyName` (key names ↔ ANSI key codes ↔ symbols),
  `Keymap` (command id → ordered shortcuts; the command listed first *owns* a shared shortcut, so a
  key runs one command; `conflicts` lists clashes), `KeymapOverrides` (JSON codec; unknown ids,
  unparsable and reserved shortcuts are reported as `KeymapIssue` and skipped), `KeymapFile`
  (injectable folder, atomic write), `ReservedShortcut.system` (⌘Q, ⌘H, ⌥⌘H, ⌘M, ⌘,, ⌘Tab,
  ⌘Space, ⌘W, ⌘N, ⌘X, ⌘A, screenshots…; ⌘C / ⌘V are allowed only for copy items / paste).
- **Ids**: `KeymapCommand` (`.pane(PaneCommand)` / `.window(WindowCommand)`), ids `pane.<case>` /
  `window.<case>`, the same as the palette's recents. Renaming a case breaks saved keymaps; a test
  pins the full list.
- **Presets** (`KeymapPreset`, public): `totalCommander` (default, exactly the M6 shortcuts:
  `PaneKeymap` + the menus, menu shortcut first; a test holds the literal table) and `finderLike`
  (Return renames, ⌘O / ⌘↓ open, Backspace doesn't go up, no F2 / F7 / F8 / ⇧F8). The preset is the
  `keymap.preset` `UserDefaults` key that onboarding writes (`totalCommander` | `finderLike`, unknown
  → Total Commander); `keymap.json` only holds per-command overrides:
  `{"version": 1, "bindings": {"pane.reload": ["f9"], "pane.newTab": []}}` (a listed command gets
  exactly those shortcuts; `[]` unbinds).
- **One source of truth**: `KeymapStore` (`@MainActor @Observable`, one per app, `.live()` reloads
  on app activation and on `UserDefaults` changes) is put in the environment of the windows and
  Settings and handed to `DualPaneCommands`. Each `DualPaneViewModel.keymap` copies it; the pane
  table (`PaneNSTableView.keyDown`), the palette (`CommandRegistry`) and the menus read it. `PaneKeymap`
  and `CommandInfo.shortcut` are gone.
- **Menus** come from the registry: `MenuLayout` only says where each command goes (File, Print slot,
  Undo/Redo, after Paste, View, Go, Commands); title, enabled state (the palette's `isAvailable`) and
  shortcut come from the command and the keymap, and SwiftUI rebuilds them when the store changes.
  `CompareCommands` is folded into the "Commands" menu; Quick Open moved from `PaletteCommands`.
  A menu item shows the first shortcut its command *owns* that a menu can hold (⌘ or ⌃, or an F-key);
  bare keys (Return, Tab, Space, arrows, letters) stay with the pane, so text fields keep them.
  AppKit offers key equivalents to the menus before `keyDown`, so a key is handled by its menu item
  or by the pane, never both; a test checks no two items share a key and each item's key resolves
  to its own command, also after remapping. Tab / ← / → / ⌘C / ⌘V commands stay without menu items
  (Edit ▸ Copy / Paste still reach the table through the responder chain).
- **Settings ▸ Keyboard** (`KeyboardSettingsView` + `KeyboardSettingsModel`): keyboard style picker,
  search (title, id or shortcut), commands grouped by category, removable shortcut chips, "Add"
  records the next key press with an `NSEvent` local monitor (Esc cancels; the event is swallowed, so
  ⌘Q is recorded and refused), reset one / Reset All… (confirmation), "Reveal keymap.json", file
  issues and save errors shown on top. Recording a key another command has moves it (the other
  command's row says so); reserved keys are refused inline; conflicts from a hand-edited file are
  shown on both rows. `DualPaneSettingsView` became a `TabView` (General + Keyboard; the Keyboard
  tab shows when a store is in the environment).
- Decisions: palette ⌘K / ⇧⌘P and the Go menu's place shortcuts (⇧⌘H, ⇧⌘D, ⇧⌘O, ⌥⌘L, ⇧⌘A) are fixed
  and reserved, not remappable. Choosing a preset keeps the user's overrides on top. The palette and
  Settings show the menu's shortcut when there is one, else the first owned one. Archive commands are
  now unavailable in the palette too when the window has no archive service (matching the menus),
  and the uninstaller sheet counts as a dialog for the palette.
- Not verified by hand: menus rebuilding live, the recorder and VoiceOver output in the running app
  (covered by model tests only). Menu key equivalents are character-based, so on non-US layouts a
  menu shortcut may not fire and the pane's key-code lookup handles it instead (same as M6).

Step C notes:
- `UI/Onboarding`: `OnboardingScene` (a single-instance `Window`, id `onboarding`, 600×460),
  `OnboardingCommands` (Help ▸ Welcome to DualPane…) and `View.presentsOnboardingAtLaunch(_:)` on the
  main window. `DualPaneApp` holds one `OnboardingModel.live()`; the App edits are those four lines.
- Pages: welcome → Full Disk Access → keyboard style → appearance → core keys (Tab, F3–F8, ⌘K,
  Space). Return continues, Esc closes (Skip), ← / → page, Back is a button. Choices are cards
  (buttons with the `isSelected` trait) rather than pickers, so ← / → stay free for paging.
- `OnboardingModel` (`@MainActor @Observable`) is a linear state machine: `start()` resets to the
  first page, `goForward()` on the last page finishes, `goBack()` stops at the first page,
  `finish()` works from any page; the red close button counts as finishing.
- Shown once per major version: `OnboardingSchedule` stores the major version (`Int`) under
  `onboarding.lastShownMajorVersion`. It shows when nothing is stored or the stored major is lower
  (`0.1.0` is major 0, so `1.0` shows it again; downgrades and minor updates don't). It is marked
  as shown when it opens by itself, not when finished, so quitting with the window open doesn't
  bring it back; only the first main window of a launch can open it.
- Full Disk Access: `FullDiskAccessChecking` protocol; `ProbingFullDiskAccessChecker` calls
  `opendir` on `~/Library/Safari`, `~/Library/Mail`, `~/Library/Application Support/com.apple.TCC`
  (first one that exists decides; `EPERM`/`EACCES` = denied, none exist = unknown). No entry or file
  content is read. Re-checked on open, on "Check Again" and on `NSApplication.didBecomeActive`.
  "Open System Settings" opens
  `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`.
- Choices go through `KeymapPresetChoosing` / `ThemeChoosing` (default:
  `UserDefaultsOnboardingPreferences`), stored as strings: `keymap.preset` = `totalCommander` |
  `finderLike`, `appearance.theme` = `system` | `light` | `dark`. Stored on click and when the user
  continues past the page (confirming the shown default); nothing is stored if the user skips
  earlier. Steps A and B should read these keys (or replace the stores with their own conformers);
  onboarding does not apply the theme or keymap itself.
- Not verified by hand: the window was not opened in a running app (no UI automation here); the
  real FDA probe was run only against temp folders in tests, never against `~/Library`.

Step A notes:
- **Model** (`Packages/Features/Sources/Features/Themes`): `Theme` (id, name, `appearance` stored as
  `base`, `ThemeColors`, `ThemeFont`, `RowDensity`), `ThemeColor` (`"system"` or `#RRGGBB` /
  `#RRGGBBAA`), `ThemeColorRole` (15 slots: background, row stripes, text, secondary text, hidden
  items, selection, cursor row, marked text, 7 Git states), `RGBAColor` (hex, WCAG luminance and
  contrast ratio). Every key of a file is optional; missing ones come from the built-in theme
  named by `base` (`system` / `light` / `dark`); unknown keys are ignored; a bad value fails the
  file. Font size is clamped to 9–24 pt. The file name is the id (`builtin.*` is reserved).
- **Built-ins** are "Follow system", "Light" and "Dark". All three use only `system` colors (dynamic
  `NSColor`s); Light/Dark force the Aqua / Dark Aqua appearance on the panes and path bars only,
  not the whole window. System slot colors are what the panes drew before, except hidden items,
  which are now `secondaryLabelColor` (dimmed like Finder). Regular density keeps the 20 pt rows.
- **Store**: `ThemeStore` (`@MainActor @Observable`) holds built-ins + user themes + skipped files
  (`ThemeIssue`, shown in Settings with the key path that failed, e.g. `colors.text`). File work
  is in `ThemeDirectory`, a `Sendable` struct with `@concurrent` methods (off the main actor).
  Writes are `.atomic` (temp file + rename); delete moves the file to the Trash (tests inject a
  real delete inside their temp dir). The selected id is `appearance.themeID` in `UserDefaults`.
  Until it is set, onboarding's `appearance.theme` (`system`/`light`/`dark`, step C) picks the
  built-in. Editor changes update memory at once and are written 400 ms after the last change
  (and on leaving the tab).
- **Reload**: no file watcher. The folder is read on launch, when the app becomes active (so a
  file edited in another editor shows up when you switch back) and when the Appearance tab opens.
  Themes with unsaved edits keep their in-memory version on reload.
- **Contrast**: `ThemeContrast.adjusted` replaces a custom text color by the system one when its
  contrast against its background (marked text: against the selection) is below 1.5:1 (practically
  invisible), or below 4.5:1 (WCAG AA) when "Increase contrast" is on. If the system text color is
  unreadable on a custom background, the background and stripes fall back too. `ThemeController`
  (UI) resolves system colors in the theme's appearance for the check and follows the
  accessibility setting live.
- **Panes**: the theme reaches `PaneView` through the SwiftUI environment
  (`.environment(ThemeController)` in the app; optional, so tests/previews work without it).
  `PaneTableView+Theme.swift` applies a changed theme: appearance, background, stripes (custom
  stripes are painted in `PaneNSTableView.drawBackground(inClipRect:)` since AppKit's alternating
  colors can't be customised), row height, then reloads only the visible rows' cells — never the
  data (`fullReloadCount` stays the same; tested). `PaneRowView` draws custom selection/cursor
  colors (muted when the pane isn't focused) and defers to AppKit with system colors.
  `PaneTextCell` switches to the marked-text color when AppKit marks its row emphasized.
- **Settings ▸ Appearance** (new tab next to General): theme picker, Duplicate, Delete… (confirmed,
  to the Trash), Reveal Themes Folder, skipped-file notes, a sample-rows preview and, for user
  themes, an editor (name, appearance, font family, size, density, a color picker + "Use System"
  per slot). Built-ins are read-only: "Duplicate" first. Strings in en + uk.
- Not verified on screen: the Settings tab, the preview, the look of forced light/dark panes in a
  window of the other appearance (path bar uses `.environment(\.colorScheme)`), custom selection
  drawing and VoiceOver output were not checked by hand; tests cover the model, store, contrast and
  the table coordinator.

Step E notes:
- **Audit result**: the code was already clean. Every `String(localized:)` in a package passes
  `bundle: .module` (checked by script), no SwiftUI `Text("…")`/`Button("…")` literal carries real
  words, and the AppKit sinks (alerts, tooltips, accessibility labels, placeholders, menu titles)
  all get localized strings. What was missing: four user-facing `RemoteError` reasons (FTP "no TLS",
  FTP line break in a name, the two private-key messages) were plain literals; they now use
  `String(localized:)` and have `uk`. Technical diagnostics ("no upload id", "HTTP 400", libarchive
  text) stay English on purpose: they are developer detail, not UI copy.
- **Catalogs**: 8 catalogs, all keys have `uk` in state `translated`. One stale key ("Files",
  unused since the server editor rewrite) was removed. Terminology made consistent: "папка" (six
  strings said "тека"), and one string that kept the English word "Endpoint" now says "Адреса
  сервісу" like the field label. VFS, Core and Operations catalogs were hand-compacted; they are
  rewritten in the Xcode layout (2 spaces, `": "`, sorted keys, trailing newline) like the rest.
- **Plurals**: 22 count strings now use string catalog plural variations (plus the existing "%lld items") (en one/other, uk
  one/few/many/other), so "1 items" is gone in English and Ukrainian agrees with the noun. Five
  strings count two things (`%lld of %lld items`, "Renamed … of … items.", "Moved … of … items to
  the Trash…", "Synchronizing… of … operations", "Comparing… items in … folders"); they use
  substitutions (`%#@items@`, `argNum` 2 for the noun after "of"). `LocalizationPluralTests` loads
  the compiled `uk.lproj` / `en.lproj` and checks 1, 2, 5, 11, 12, 21 and 24. Strings where the
  number is not followed by a noun ("Done, %lld skipped", "…and %lld more.") were left alone.
- **Check**: `scripts/check-localizations.sh [root]` walks every `.xcstrings` and exits 1 when a key
  has no `uk`, `uk` is not `translated` or empty, a plural lacks one/few/many/other, a key is stale,
  or a plain translation has different format specifiers than the key. Keys with
  `"shouldTranslate": false` are skipped. **CI should call it** (not added here; `.github` is not
  part of this step). Steps D and later add their own keys: run the script before merging.
- Not done: Info.plist strings (privacy descriptions) are English only; they live in
  `project.yml`, which this step did not touch. Ukrainian wording was written without a native
  review; the plural forms are tested, the phrasing is not.

## Risks
- **Keymap vs. menus.** SwiftUI menu shortcuts are static per build of the `Commands` body. The
  menus must rebuild when the keymap changes, and the pane's own key handling must use the same
  table, or a remapped key would fire two commands.
- **Plugins and safety.** JavaScript runs user-installed code. It gets no direct file system or
  network access; every change goes through the operation engine, so Trash, conflicts and undo
  still apply. A runaway script is stopped by the time limit.
- **Themes and accessibility.** User colors can make text unreadable. "Increase contrast" and
  VoiceOver must still work; the built-in themes use system colors.

## Follow-ups (wave 3)
Open items from M5–M7 that need no accounts or signing:
- ✅ **Search results as a folder.** "Feed to pane" shows the search results in a pane as a read-only virtual folder, where the usual commands (copy, move, Trash, view) work on them.
- ✅ **Archive passwords.** Encrypted zip/7z/rar ask for a password. It is kept only in memory for the session (or in the Keychain if the user chooses), and a wrong password is retried.

## Follow-up: search results in pane — notes
Design: `docs/adr/0018-search-results-as-a-virtual-folder.md`. Summary of what was built and chosen.

- **Provider.** `Features/Search/SearchResultsProvider.swift`: a read-only `FileSystemProvider`
  over the hits. Items keep their **real paths** on the searched provider (`backing`), so the
  mapping back is the identity. Reads and listing of any other path pass through to `backing`;
  `write/move/delete/makeDirectory` throw `VFSError.unsupported`; `watch` is `nil`. First listing =
  the search's snapshot; later ones `stat` each hit (8 at a time), drop vanished ones and refresh
  size/date (other errors keep the hit). `SearchQuery.summary` gives the title text.
- **Panes.** `PaneViewModel.operationProvider` (real provider for rows) vs `provider` (the
  read-only folder, for creating things). F5/F6/F8/⇧F8/⌘C/F3/⇧F4/F4/rename/archive use the first;
  new folder/file, paste, drop and batch rename the second, so they are refused. `canPerform`
  passes `folder:` capabilities to `PaneCommand.isSupported`. Drag items are tagged with the real
  provider id, so dropping them in the other pane works.
- **Showing.** `DualPaneViewModel.showSearchResultsInPane()` (`UI/Search/DualPaneViewModel+SearchResults.swift`)
  replaces the visible tab of the active pane that browses the searched file system (the other
  pane if the active one doesn't). Path bar: magnifier + `Search: <query>` (`Search results` for an
  empty pattern). The table is flat (`isFlat`): no indent or triangles; the Name cell tooltip and
  the status bar show the folder of the highlighted result.
- **Leaving.** Backspace (`goUp` at the root), ⌘[ (`goBack` with no history) and `onExitRoot`
  put a fresh pane on the old folder back (same pattern as archives). Return on a folder result
  and "Reveal in Folder" swap in the real folder (the hit selected; hidden hits turn hidden files
  on). Press the command again to get the results back: the search window keeps them.
- **Command.** `WindowCommand.showSearchResults` (id `window.showSearchResults`), default **⇧⌘↩**
  (not reserved, no conflict; ⌘↩ is "Search" inside the sheet and "Open" in Quick Open). File menu
  after Find Files…, ⌘K palette "Show Search Results in Pane". Enabled when the last search
  finished with hits and no other dialog is up (it also works from the search sheet, where the
  menu does not see the window, so the sheet has its own ⇧⌘↩ button).
- **Search window.** New button "Show All in Pane". The old "Show in Pane" (reveal one hit in its
  folder, ⌘R) is now **"Reveal in Folder"**, so the two don't share a name.
- **Strings.** 6 new UI keys (en + uk); 4 in Features (the refusal's operation names). No count
  appears in them, so no new plural forms. The old key "Show in Pane" was removed.
- **Tests.** `SearchResultsProviderTests` (Features: listing/batching, real paths, read-only
  refusal, vanished results, the contract suite) and `SearchResultsPaneTests` (UI: label,
  Backspace/⌘[, folder result, reveal, F5/F6/F8/rename/F3 on the real file, read-only commands,
  reload drops vanished hits, palette/keymap/menu). Features now links `VFSContract` in its tests.
- **Not done / limits.** Hits found after the snapshot don't appear (search again). A results
  pane has no live watching. Content-match previews (line numbers) are not shown in the pane.
  Opening an archive from a results pane should return to the results on exit (`makeSibling` keeps
  the provider and hooks); this is by code reading, not tested.
  Not tried in the running app (no UI run in this environment): the tooltip, the magnifier icon
  and the sheet button's shortcut are checked by code only.

## Follow-up: archive passwords — notes
Design: ADR 0015, section "Passwords". Summary of what was built and chosen.

- **What opens.** Password-protected **zip** (ZipCrypto and WinZip AES-128/192/256): libarchive
  3.7 can decrypt only these. Encrypted **7z and rar** (including 7z with encrypted names, `-mhe`)
  are not decryptable by libarchive at all ("…is encrypted, but currently not supported"), so they
  fail with a clear `ArchiveError.unsupportedEncryption` and **no prompt** (a password could not
  be used). Encrypted 7z entries with plain headers are still listed; reading them gives the same
  error. Supporting them would need a vendored 7-Zip/unrar decoder: an ADR of its own.
- **Detection.** One header pass builds the index as before (zip names are not encrypted); entries
  with `archive_entry_is_encrypted` are noted, and `archive_format()` says whether it is a zip.
  The smallest encrypted file is the "probe".
- **Prompt and check.** `ArchiveUnlocker` (Providers/Archive): remembered password first, then
  `ArchivePasswordPrompter.archivePassword(for:failedBefore:)` (new protocol in Connections, next
  to `AuthPrompter`). Each candidate is checked by decrypting the probe (all of it up to 1 MiB, so
  ZipCrypto's 1-in-256 false accept is caught by the CRC). Wrong → re-prompt with
  `failedBefore: true`; after **3** wrong passwords `ArchiveError.wrongPassword`; Cancel throws
  `CancellationError`, which the UI already ignores (a spooled temp copy is deleted as usual).
  libarchive's messages are mapped in `ArchiveReader.classify` ("Passphrase required…" →
  `encrypted`, "Incorrect passphrase" / CRC / AES auth mismatch in an encrypted entry →
  `wrongPassword`, other "encrypt…" → `unsupportedEncryption`).
- **Lifetime.** The accepted password lives in an `ArchivePassword` owned by the
  `ArchiveProvider` (so: while the archive is open). Every read (view, Quick Look, F5 copy out,
  open-in-app through the remote-edit temp copy) passes it to `archive_read_add_passphrase`; the
  temp/.dpart rules are those of the existing flows, nothing new writes plaintext to disk.
  Reopening the archive later asks again unless it was remembered.
- **Keychain.** "Remember in Keychain" (off by default for archives) stores it through the
  `SecretStore` protocol, in the app a `KeychainSecretStore(service: "app.dualpane.archives")`
  (new `label:` parameter: "DualPane archive password"), as `SecretKey.Kind.archivePassword`. The
  key's UUID is the first 16 bytes of SHA-256(provider id, path, size, mtime in seconds): no path or
  password in the account name. A remembered password that no longer works is removed. A changed
  archive (new size/date) simply isn't found and is asked again; its old item stays in the
  Keychain (no cleanup yet).
- **Memory hygiene — what Swift can and can't guarantee.** `ArchivePassword` copies the bytes
  into its own buffer and wipes it with `memset_s` in `deinit`; libarchive copies it per reader and
  wipes its copy in `archive_read_free`. Not wiped: the `String` from the SwiftUI `SecureField`
  and in `SecretAnswer` (immutable values, storage owned by the runtime), the AppKit field editor,
  and `Data` handed to Keychain Services. Freed memory isn't cleared by Swift. The password is
  never logged, never in an error, never in `description` (`ArchivePassword(redacted)`), never in
  UserDefaults or files.
- **UI.** `AuthPromptCenter` conforms to the new protocol; `AuthQuestion.profile` became optional
  (`nil` for archives) and `Kind` gained `.archivePassword(name:failedBefore:)`. The same sheet
  shows "Password for the archive “x”", an "Open" button, and "The password is wrong. Try again."
  `MainWindowView` creates a prompt center even when servers are unavailable.
- **Out of scope.** Creating encrypted archives (Create Archive stays unencrypted). 7z/rar
  decryption (above).
- **Tests.** `ArchivePasswordTests` (fixtures made at test time with `/usr/bin/zip -P` and
  `bsdtar --options zip:encryption=aes256 --passphrase`; suite skipped if a tool is missing):
  correct password lists/reads/ranges for both methods, wrong → re-prompt, 3 wrong → error,
  Cancel (spool cleaned), remembered password via `InMemorySecretStore`, stale remembered password
  forgotten, no prompter → locked entries, hand-built 7z with an encrypted header → unsupported
  without a prompt, identity hashing. `ArchivePasswordLeakTests`: errors, descriptions and the
  process's own `OSLogStore` entries never contain the password; libarchive message mapping.
  UI: `AuthPromptCenterTests.archivePasswordIsAskedWithoutAProfile`.
- **Non-ASCII passwords.** A zip stores no encoding for its password, so the bytes must match the
  archiver's exactly, and macOS tools disagree on NFC ("ä" = U+00E4) vs NFD ("a" + U+0308).
  `ArchivePassword.forms(of:)` gives the typed text as given, then its NFC and NFD forms (compared
  by UTF-8 bytes, duplicates dropped), and `ArchiveUnlocker` verifies them in that order without
  asking again. The form that verifies is the one kept for every later read of that archive and,
  with "Remember in Keychain", the one stored (byte for byte). Every candidate is an
  `ArchivePassword` (wiped buffer); rejected ones are wiped when dropped. A remembered password is
  used as stored (no variants). Legacy code pages (CP437, Windows-1251) are **not** tried: they
  would need a lossy `String` -> bytes step per encoding and old archivers that use them are rare.
  Tests (`ArchivePasswordUnicodeTests`): fixtures by `/usr/bin/zip -P` with explicit NFC and NFD
  password bytes; typed in either form, both open, the remembered form equals the archive's bytes,
  and a different password is still wrong. Note for fixtures: `Process` arguments are converted to
  the file-system (NFD) form, so the exact bytes go in as octal `printf` escapes in an ASCII `sh`
  command (`EncryptedArchiveFixtures.makeZip(passwordBytes:in:)`). That was the cause of the
  earlier "ä did not match" fixture failure.
- **Limits / not verified.** Rar and real 7-Zip-made encrypted archives were not tried (no tools
  here). The sheet was not tried in the running app.

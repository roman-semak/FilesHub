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
| B | **Keymap editor and file-based config.** A `Keymap` that maps command ids (`PaneCommand` / `WindowCommand`) to shortcuts, with the Total Commander defaults as the base layer and user overrides in `~/Library/Application Support/DualPane/keymap.json`. Conflict detection (same shortcut twice, system shortcuts like ⌘Q). Settings ▸ Keyboard tab: searchable list of commands, record a shortcut, reset one or all. Menus, the pane key handling and the palette all read the keymap, so the menu items come from the command registry (the M6 follow-up). | UI (Palette, Window, Pane), Features | defaults equal today's shortcuts, overrides, conflicts, round-trip, menus and palette agree |
| C ✅ | **Onboarding.** A first-launch window: what DualPane is, Full Disk Access (why, how to grant it, check the state, open System Settings), default keymap choice (Total Commander or Finder-like), theme, and a short tour of the core keys. Reopen it from Help. Shown once per major version. | UI/Onboarding, App | state machine, "shown once" flag, FDA check stubbed |
| D | **Plugin system (JavaScriptCore).** Plugins are folders with `manifest.json` + `main.js` in `~/Library/Application Support/DualPane/Plugins`. A plugin can add commands (palette and keymap), read the selection and paths, run file operations through the operation engine (never direct writes), and show messages. Each plugin runs in its own `JSContext` on its own actor, with a time limit per call and no network or file access beyond the API. Plugins are disabled until the user enables them. ADR 0016. Providers written in JS are out of scope for M7. | Plugins (new), UI, App | manifest parsing, API surface, time limit, errors from JS, disabled by default, operations go through the engine |
| E | **en/uk localization audit.** Every user-visible string goes through `String(localized:)`; every catalog has `uk` for every key, with no stale keys; plurals use string catalog variations; a test or script fails CI on a missing `uk` translation. | all | catalog completeness check |
| F | **Mount remote as disk (File Provider extension).** Needs a new app extension target, its own entitlements and signing (Apple Team ID): waits for Roman. | App, new target | — |
| G | **Licensing.** Needs a decision on the model (paid, trial, donation) and a license service account: waits for Roman. | — | — |

Wave 1: A, B and C in parallel. Wave 2: D and E. F and G wait for Roman.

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

## Risks
- **Keymap vs. menus.** SwiftUI menu shortcuts are static per build of the `Commands` body. The
  menus must rebuild when the keymap changes, and the pane's own key handling must use the same
  table, or a remapped key would fire two commands.
- **Plugins and safety.** JavaScript runs user-installed code. It gets no direct file system or
  network access; every change goes through the operation engine, so Trash, conflicts and undo
  still apply. A runaway script is stopped by the time limit.
- **Themes and accessibility.** User colors can make text unreadable. "Increase contrast" and
  VoiceOver must still work; the built-in themes use system colors.

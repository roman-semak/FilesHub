# DualPane

A native macOS dual-pane file manager: keyboard-first, fast on huge folders, with local, remote and cloud file systems behind one VFS abstraction.

See [CLAUDE.md](CLAUDE.md) for the architecture rules and [docs/ROADMAP.md](docs/ROADMAP.md) for the milestones.

## Install

1. Download `DualPane-<version>.dmg` (or the `.zip`) from the repository's **Releases** page on GitHub.
2. Open the DMG and drag **DualPane** into **Applications**.
3. First launch: the app is signed ad hoc (no Apple Developer account), so Gatekeeper blocks it. Either
   press **Done**, open **System Settings ▸ Privacy & Security** and click **Open Anyway**, or remove the
   quarantine flag once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/DualPane.app
   ```

**Full Disk Access.** DualPane needs it to browse protected folders. Open System Settings ▸ Privacy & Security ▸
Full Disk Access, switch **DualPane** on (add it with **+** if it isn't listed) and relaunch the app. macOS ties
the grant to the app's code signature, and every ad-hoc build is signed differently, so you may have to grant it
again after each update: remove the old DualPane entry with **−**, then add it again.

**Updates.** *DualPane ▸ Check for Updates…* looks at the latest GitHub release and opens its download page. Nothing is
downloaded or installed automatically; replace the app in Applications yourself.

## Deleting files

Select files or folders in the active pane, then:

| Action | Shortcuts | What happens |
| --- | --- | --- |
| **Move to Trash** | ⌘⌫ or F8 | The items go to the Trash right away, without a prompt. Undo (⌘Z) puts them back. |
| **Delete permanently** | ⌥⌘⌫ or ⇧F8 | A confirmation dialog appears first. Cancel is the default button, so Return never deletes anything by accident. There is no undo. |

Both commands are also in the menu bar, in the command palette (⌘K) and in the right-click menu: right-click a file
or folder (the row under the pointer is selected first, unless it is already part of the selection) and choose
**Move to Trash** or **Delete Permanently**. Right-clicking the empty part of a pane offers New Folder, New File, Paste,
Reload and Show/Hide Hidden Files instead. New Folder and New File are in the file menu too, so they are reachable in a
folder that has no empty space left.

- **Remote locations.** FTP, S3 and similar servers have no Trash. ⌘⌫ and F8 do not delete silently there: they show the
  permanent-delete confirmation, which says the items will be deleted immediately.
- **Moves between file systems** (for example local to S3) are a copy followed by a delete of the source. DualPane asks
  before it starts one, and removes each source file only after its copy succeeded.
- The commands are disabled in a location whose provider can't delete.

## Archives

Return or a double-click on a `.zip`, `.tar.gz` or other archive opens it as a folder in the same pane. To get out there
are five ways: the **Exit Archive** button at the left of the path bar, the **`..`** row above the list (one level up,
and out of the archive from its root), **Back** (⌘[), **Go Up** (⌘↑ or Backspace) and the Back and Up arrows in the
toolbar. Any of them returns to the folder that holds the archive, with the cursor on it. Go ▸ Exit Archive leaves
from a subfolder in one step.

## Toolbar

The window toolbar has **Back**, **Forward** and **Up** arrows at the left and quick buttons for **New Folder**, **New File**, **Copy to Other Pane** (F5) and **Move to Other
Pane** (F6). They act on the active pane, and a button is grey when that pane can't do the command (for example on a
read-only server). Hover a button to see its name and key.

## Favorites

The sidebar's Favorites hold Home, Desktop, Documents, Downloads and Applications. You can pin any local folder next
to them in three ways: right-click a folder and choose **Add to Favorites** (right-click the empty part of a pane for
**Add Current Folder to Favorites**), press ⌃⌘T on a selected folder (also in the ⌘K palette), or drag a folder from
a pane or from Finder onto the sidebar. Pinned folders also appear in the Go menu and are kept between launches.
Right-click a pinned folder in the sidebar and choose **Remove from Favorites** to take it off; the standard places
stay. Folders on servers and inside archives can't be pinned.

## Creating folders and files

**New Folder** (⇧⌘N, F7) and **New File** (⌥⌘N) create the item inside the folder you have selected; the menu item says
so (*New Folder in "Docs"*) and the folder opens in place to show it. With a file, several rows or nothing selected, the
item is created in the folder the pane shows. Right-clicking the empty part of a pane selects nothing, so New Folder
there always means the shown folder.

## View modes

Each pane shows its folder as a **list** (columns for size and date), as **icons** or as a **grid** of large previews.
Pick the mode with the three buttons at the right of the pane's status bar, in the View menu, or with ⌘1, ⌘2 and ⌘3.
The slider next to the buttons (and ⌘+, ⌘− and ⌘0 for bigger, smaller and actual size) changes the text size in the
list and the icon or preview size in the other modes. Every mode remembers its own size, and new tabs and the next
launch start with your last choice.

Icons and grid modes keep selection, open, Quick Look, drag and drop, the right-click menu and the keyboard (arrow keys
move through the tiles). They do not expand folders in place, rename a name in place or sort by a column header: use
the list for those.

The **Keyboard Shortcuts** section at the bottom of the sidebar lists the most used commands with their current keys.
It is closed until you open it, and it follows the keymap you chose in Settings.

## Website

The project website (English and Ukrainian) is plain static HTML and CSS in [`site/`](site/). GitHub Pages deploys it to
<https://roman-semak.github.io/FilesHub/>; there is no build step.

## Requirements

- macOS 14+, Xcode 16+ (Swift 6)
- `brew install xcodegen swiftlint swiftformat`

## Commands

```bash
xcodegen generate                                         # after any project.yml change
xcodebuild -scheme DualPane -destination 'platform=macOS' build
xcodebuild -scheme DualPane -destination 'platform=macOS' test
swift test --package-path Packages/VFS                    # fast package-level tests
swiftformat . && swiftlint --strict
```

The `.xcodeproj` is generated and is not committed. Edit `project.yml` instead.

## Run your own build

```bash
scripts/install-local.sh             # build and put DualPane in /Applications
scripts/install-local.sh --enable    # also rebuild after each commit or merge on main
scripts/install-local.sh --disable
```

A running DualPane is not quit; restart it to use the new build. Automatic builds log to `.build/install-local.log`.
Each ad-hoc build has a new signature, so macOS may ask again for Full Disk Access and saved Keychain passwords.
To avoid that, create a certificate in Keychain Access (Certificate Assistant ▸ Create a Certificate…, Self Signed
Root, type Code Signing, trusted for code signing) and run `git config dualpane.signIdentity "<its name>"`.

## Build a release

```bash
scripts/release.sh
```

It runs `xcodegen generate`, builds the Release configuration with ad-hoc signing and writes
`DualPane-<version>.zip` and `DualPane-<version>.dmg` to `build/release/` (git-ignored), then prints their SHA-256
checksums. The version comes from `CFBundleShortVersionString` (set in `project.yml`).

To publish: set the version in `project.yml`, write `docs/releases/v<version>.md`, then push the tag `v<version>`.
The **Release** workflow builds the files and creates the GitHub release.

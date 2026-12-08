#!/usr/bin/env bash
# Builds DualPane from this checkout and puts it in /Applications, without making a release.
#
# Usage:
#   scripts/install-local.sh             build and install now
#   scripts/install-local.sh --enable    also do it automatically after each commit or merge on main
#   scripts/install-local.sh --disable   stop doing it automatically
#
# A running DualPane is never quit: that could cut off a file operation. The new build starts at the
# next launch. Locally built apps have no quarantine flag, so Gatekeeper does not block them.
set -euo pipefail

# Hooks started from a GUI git client don't see Homebrew (xcodegen).
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

case "${1:-}" in
--enable)
    git config core.hooksPath scripts/git-hooks
    echo "Automatic install is on (after commits and merges on main)."
    ;;
--disable)
    git config --unset core.hooksPath || true
    echo "Automatic install is off."
    exit 0
    ;;
"" | --background) ;;
*)
    echo "usage: scripts/install-local.sh [--enable|--disable]" >&2
    exit 2
    ;;
esac

state="$root/.build"
lock="$state/install-local.lock"
pending="$state/install-local.pending"
mkdir -p "$state"

notify() {
    osascript -e "display notification \"$1\" with title \"DualPane\"" >/dev/null 2>&1 || true
}

build_and_install() {
    xcodegen generate --quiet
    # A self-signed certificate of your own keeps Full Disk Access and Keychain grants across builds:
    #   git config dualpane.signIdentity "<certificate name>"
    # Without it the build is ad hoc ("-") and macOS treats every build as a new app.
    local identity
    identity="$(git config dualpane.signIdentity || echo -)"
    xcodebuild -scheme DualPane -configuration Release -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$state/xcode" ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" \
        build -quiet

    local app="$state/xcode/Build/Products/Release/DualPane.app"
    local dest="/Applications/DualPane.app"
    local staged="/Applications/.DualPane-new.app"
    local trash
    trash="$(mktemp -d "${TMPDIR:-/tmp}/dualpane-old.XXXXXX")"

    # Copy next to the destination first, then swap by renaming: the app is never half-written.
    [[ -e "$staged" ]] && mv "$staged" "$trash/stale.app"
    ditto "$app" "$staged"
    [[ -e "$dest" ]] && mv "$dest" "$trash/DualPane.app"
    if ! mv "$staged" "$dest"; then
        mv "$trash/DualPane.app" "$dest"
        return 1
    fi
    # Only the old copy that was just moved into this script's own temp dir.
    find "$trash" -depth -delete 2>/dev/null || true
}

# One build at a time. A commit made during a build leaves `pending`, so the running one builds again.
touch "$pending"
if ! mkdir "$lock" 2>/dev/null; then
    if kill -0 "$(cat "$lock/pid" 2>/dev/null || echo 0)" 2>/dev/null; then
        echo "A build is already running; it will pick up the latest changes."
        exit 0
    fi
    # Left over from a build that was killed.
    find "$lock" -depth -delete
    mkdir "$lock"
fi
echo $$ >"$lock/pid"
trap 'find "$lock" -depth -delete 2>/dev/null || true' EXIT

while [[ -e "$pending" ]]; do
    rm -f "$pending"
    echo "==> $(date '+%F %T') building $(git rev-parse --short HEAD)"
    # Run in a subshell so `set -e` still applies inside while the failure is handled here.
    set +e
    (
        set -e
        build_and_install
    )
    status=$?
    set -e
    if [[ $status -ne 0 ]]; then
        notify "Build failed. See .build/install-local.log"
        echo "==> failed" >&2
        exit "$status"
    fi
done

if pgrep -f "^/Applications/DualPane.app/Contents/MacOS/DualPane" >/dev/null; then
    notify "New version installed. Restart DualPane to use it."
    echo "==> installed; restart DualPane to use the new version"
else
    notify "New version installed."
    echo "==> installed"
fi

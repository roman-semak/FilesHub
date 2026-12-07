#!/usr/bin/env bash
# Builds an ad-hoc signed Release of DualPane and packs it for GitHub Releases:
#   build/release/DualPane-<version>.zip   (ditto archive, keeps the bundle intact)
#   build/release/DualPane-<version>.dmg   (drag-to-Applications disk image)
#
# No Apple Developer account is involved (ADR 0002, amendment): the app is signed ad hoc through the
# build setting CODE_SIGN_IDENTITY=-, so on first launch the user must allow it (Privacy & Security ▸ Open Anyway).
# The script never signs, notarizes or touches the keychain itself.
#
# Usage: scripts/release.sh        (needs xcodegen and Xcode; run from anywhere)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="$root/build/release"

# Everything temporary (derived data, DMG staging) lives in one dir that only this script creates.
work="$(mktemp -d "${TMPDIR:-/tmp}/dualpane-release.XXXXXX")"
cleanup() {
    # Delete only the files this script created, inside its own temp dir (no recursive rm).
    find "$work" -depth -delete 2>/dev/null || true
}
trap cleanup EXIT

cd "$root"
echo "==> Generating the Xcode project"
xcodegen generate

echo "==> Building Release (ad-hoc signed, Apple Silicon only)"
xcodebuild -scheme DualPane -configuration Release -destination 'platform=macOS' \
    -derivedDataPath "$work/derived" ARCHS=arm64 CODE_SIGN_IDENTITY=- build -quiet

app="$work/derived/Build/Products/Release/DualPane.app"
[[ -d "$app" ]] || { echo "error: build did not produce $app" >&2; exit 1; }

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ -n "$version" ]] || { echo "error: no CFBundleShortVersionString in the built Info.plist" >&2; exit 1; }
echo "==> Version $version"

mkdir -p "$out"
zip="$out/DualPane-$version.zip"
dmg="$out/DualPane-$version.dmg"
# Existing artifacts of the same version are replaced.
rm -f "$zip" "$dmg"

echo "==> Creating $(basename "$zip")"
ditto -c -k --keepParent "$app" "$zip"

echo "==> Creating $(basename "$dmg")"
staging="$work/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/DualPane.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname DualPane -srcfolder "$staging" -format UDZO -ov "$dmg" >/dev/null

echo
echo "Artifacts in $out:"
ls -lh "$zip" "$dmg" | awk '{print "  " $5 "  " $9}'
echo
echo "SHA-256:"
(cd "$out" && shasum -a 256 "$(basename "$zip")" "$(basename "$dmg")")

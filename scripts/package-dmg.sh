#!/bin/bash
# Packages a signed Greece.app as a drag-to-Applications disk image and signs the image too.
#
#   scripts/package-dmg.sh path/to/Greece.app path/to/Greece.dmg signing-identity
#
# Used by the release workflow and by scripts/release.sh.
set -euo pipefail
if [[ $# -ne 3 ]]; then
  echo "Usage: scripts/package-dmg.sh path/to/Greece.app path/to/Greece.dmg signing-identity" >&2
  exit 1
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
app="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
mkdir -p "$(dirname "$2")"
dmg="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
identity="$3"
command -v create-dmg >/dev/null || { echo "Install create-dmg: brew install create-dmg" >&2; exit 1; }

codesign --verify --deep --strict "$app"
# An ad-hoc Greece can't show previews: its extensions' App Group only opens to team-signed code.
# (Captured first: under pipefail, `codesign | grep -q` can fail when grep stops reading early.)
details="$(codesign -dvv "$app" 2>&1)"
if [[ "$details" == *"Signature=adhoc"* ]]; then
  echo "Greece.app is ad-hoc signed; release builds must be signed with the team's certificate." >&2
  exit 1
fi

staging="$(mktemp -d -t greece-dmg)"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/payload"
ditto "$app" "$staging/payload/Greece.app"
swift "$repo/scripts/dmg-background.swift" "$staging/background.png"
create-dmg --overwrite --volname Greece \
  --window-pos 200 140 --window-size 680 440 \
  --background "$staging/background.png" \
  --icon-size 112 --text-size 14 \
  --icon Greece.app 180 220 --hide-extension Greece.app \
  --app-drop-link 500 220 --filesystem APFS --format ULFO \
  --no-internet-enable "$dmg" "$staging/payload" >/dev/null
hdiutil verify "$dmg" >/dev/null
codesign --force --sign "$identity" --timestamp "$dmg"
echo "Packaged $dmg"

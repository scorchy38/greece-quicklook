#!/bin/bash
# Builds a universal Release on this Mac, signs it, packages a drag-to-Applications DMG, and
# notarizes it when a Developer ID certificate and a notarytool profile are available.
# Published releases are built by .github/workflows/release.yml instead, which also signs the
# update feed.
#
#   scripts/release.sh [output-dir]
#
# Environment:
#   GREECE_SIGNING_IDENTITY  signing identity (default: first "Developer ID Application", else "Apple Development")
#   GREECE_NOTARY_PROFILE    `xcrun notarytool store-credentials` profile name, required to notarize
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$repo/build/release}"
mkdir -p "$out"
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }
command -v create-dmg >/dev/null || { echo "Install create-dmg: brew install create-dmg" >&2; exit 1; }

identity="${GREECE_SIGNING_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
fi
developer_id=1
if [[ -z "$identity" ]]; then
  identity="Apple Development"
  developer_id=0
fi
echo "Signing with: $identity"

cd "$repo"
xcodegen generate --quiet
xcodebuild -project Greece.xcodeproj -scheme Greece -configuration Release \
  -derivedDataPath "$out/dd" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="$identity" OTHER_CODE_SIGN_FLAGS="--timestamp" build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
app="$out/dd/Build/Products/Release/Greece.app"
codesign --verify --deep --strict "$app"
# Building registers the product's extensions with macOS; don't let a packaging build take over
# Quick Look from the installed copy. (Not `lsregister -u`: it can drop the shared bundle IDs.)
for appex in "$app"/Contents/PlugIns/*.appex; do pluginkit -r "$appex" 2>/dev/null || true; done
version="$(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
dmg="$out/Greece-$version.dmg"

"$repo/scripts/package-dmg.sh" "$app" "$dmg" "$identity"

if [[ $developer_id -eq 1 && -n "${GREECE_NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$GREECE_NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
  spctl --assess --type open --context context:primary-signature -v "$dmg"
  echo "Notarized: $dmg"
else
  echo "Built: $dmg"
  echo "Not notarized. Other Macs will block it until it is signed with a Developer ID Application"
  echo "certificate and notarized (set GREECE_NOTARY_PROFILE after: xcrun notarytool store-credentials)."
fi

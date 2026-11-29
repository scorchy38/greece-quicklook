#!/bin/bash
# Build phase of the Greece target: signs Sparkle's helpers as part of Greece.
#
# Sparkle ships Autoupdate, Updater.app and its XPC services ad-hoc signed, and Xcode's "sign on
# copy" re-signs only the framework's own bundle, not the programs inside it. Signed here, in
# Sparkle's documented order, with Greece's identity and the hardened runtime, every executable
# in Greece belongs to its team: notarization accepts it, and the helpers that install updates
# run as Greece. Xcode signs Greece.app itself after this phase, sealing the result.
set -euo pipefail
identity="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [[ "${CODE_SIGNING_ALLOWED:-YES}" != "YES" || -z "$identity" || "$identity" == "-" ]]; then
  exit 0   # Unsigned or ad-hoc builds keep Sparkle as it ships.
fi
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
helpers="$framework/Versions/B"
flags=(--force --sign "$identity" --options runtime)
# Release builds pass --timestamp (and CI its keychain) through OTHER_CODE_SIGN_FLAGS.
read -r -a extra <<< "${OTHER_CODE_SIGN_FLAGS:-}"
if [[ " ${extra[*]:-} " != *" --timestamp"* ]]; then extra+=(--timestamp=none); fi
# Sparkle's documented commands: only the downloader keeps its entitlements.
codesign "${flags[@]}" "${extra[@]}" "$helpers/XPCServices/Installer.xpc"
codesign "${flags[@]}" "${extra[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
codesign "${flags[@]}" "${extra[@]}" "$helpers/Autoupdate"
codesign "${flags[@]}" "${extra[@]}" "$helpers/Updater.app"
codesign "${flags[@]}" "${extra[@]}" "$framework"

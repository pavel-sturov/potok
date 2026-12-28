#!/bin/bash
# Package the existing Release build. Leave the app's signature intact.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/Potok.app"
image="$PWD/build/Potok.dmg"
[ -f "$app/Contents/Resources/ThirdPartyNotices.txt" ]
codesign --verify --deep --strict "$app"
entitlements="$(codesign -d --entitlements - "$app" 2>/dev/null)"
if grep -q 'com.apple.security.get-task-allow' <<<"$entitlements"; then
  echo "Refusing to package a debuggable build." >&2
  exit 1
fi
grep -q 'com.apple.security.app-sandbox' <<<"$entitlements" || exit 1
stage="$(mktemp -d "$PWD/build/dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

ditto "$app" "$stage/Potok.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Potok -srcfolder "$stage" -fs HFS+ -format UDZO "$image"
hdiutil verify -quiet "$image"
(cd build && shasum -a 256 Potok.dmg > Potok.dmg.sha256)
echo "$image"

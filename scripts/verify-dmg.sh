#!/bin/bash
# Mount an image read-only and verify the actual contents users install.
set -euo pipefail
image="${1:-build/Potok.dmg}"
mount="$(mktemp -d)"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rmdir "$mount" 2>/dev/null || true' EXIT
hdiutil verify -quiet "$image"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$image"
app="$mount/Potok.app"
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict "$app"
entitlements="$(codesign -d --entitlements :- "$app" 2>/dev/null)"
test "$(plutil -extract com\\.apple\\.security\\.app-sandbox raw -o - - <<<"$entitlements")" = true
if grep -q 'com.apple.security.get-task-allow' <<<"$entitlements"; then
  echo "Refusing to publish a debuggable build." >&2
  exit 1
fi
test "$(lipo -archs "$app/Contents/MacOS/Potok")" = arm64
test -s "$app/Contents/Resources/ThirdPartyNotices.txt"
for locale in en zh-Hans es de ru; do
  for table in Localizable InfoPlist; do
    test -s "$app/Contents/Resources/$locale.lproj/$table.strings"
  done
done
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
if [ -n "${2:-}" ]; then test "v$version" = "$2"; fi
echo "Verified Potok $version for Apple silicon"

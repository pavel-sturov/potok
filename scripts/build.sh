#!/bin/bash
# Builds Potok.app into build/. Usage: scripts/build.sh [Debug|Release]
set -o pipefail
unset SDKROOT
cd "$(dirname "$0")/.."
CONF="${1:-Release}"
DD="${POTOK_DERIVED_DATA:-build/DerivedData}"
xcodebuild -project Potok.xcodeproj -scheme Potok -configuration "$CONF" -derivedDataPath "$DD" build 2>&1 \
  | grep -E '(error|warning):|\*\* BUILD' | grep -v 'appintentsmetadataprocessor' | sort -u
[ "${PIPESTATUS[0]}" = 0 ] || exit 1
rm -rf build/Potok.app && ditto "$DD/Build/Products/$CONF/Potok.app" build/Potok.app
echo "$PWD/build/Potok.app"

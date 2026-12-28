#!/bin/bash
# Builds the static torrent engine (libtorrent + OpenSSL) into Vendor/dist.
# Everything is pinned and checksummed; nothing is installed system-wide.
set -euo pipefail
unset SDKROOT CPATH LIBRARY_PATH

LT=2.1.3
BOOST=1.93.0
SSL=3.5.10
CMAKE=4.5.2

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V="$ROOT/Vendor"; SRC="$V/src"; WORK="$V/work"; TOOLS="$V/tools"; DIST="$V/dist"
export MACOSX_DEPLOYMENT_TARGET=26.0
SDK="$(xcrun --sdk macosx --show-sdk-path)"
JOBS="$(sysctl -n hw.ncpu)"
mkdir -p "$SRC" "$WORK" "$TOOLS" "$DIST"

fetch() { # url file sha256
  local out="$SRC/$2"
  [ -f "$out" ] || { echo "↓ $2"; curl -fL --retry 3 -sS -o "$out.part" "$1"; mv "$out.part" "$out"; }
  local got; got="$(shasum -a 256 "$out" | cut -d' ' -f1)"
  if [ "$got" != "$3" ]; then echo "checksum mismatch for $2: $got"; exit 1; fi
}

GH=https://github.com
fetch "$GH/arvidn/libtorrent/releases/download/v$LT/libtorrent-rasterbar-$LT.tar.gz" lt.tar.gz "$(cat "$ROOT/scripts/sums/lt")"
fetch "$GH/boostorg/boost/releases/download/boost-$BOOST/boost-$BOOST-b2-nodocs.tar.xz" boost.tar.xz "$(cat "$ROOT/scripts/sums/boost")"
fetch "$GH/openssl/openssl/releases/download/openssl-$SSL/openssl-$SSL.tar.gz" ssl.tar.gz "$(cat "$ROOT/scripts/sums/ssl")"
fetch "$GH/Kitware/CMake/releases/download/v$CMAKE/cmake-$CMAKE-macos-universal.tar.gz" cmake.tar.gz "$(cat "$ROOT/scripts/sums/cmake")"

[ -d "$WORK/lt" ]    || { mkdir "$WORK/lt";    tar xf "$SRC/lt.tar.gz"    -C "$WORK/lt"    --strip-components 1; }
[ -d "$WORK/ssl" ]   || { mkdir "$WORK/ssl";   tar xf "$SRC/ssl.tar.gz"   -C "$WORK/ssl"   --strip-components 1; }
[ -d "$TOOLS/cmake" ]|| { mkdir "$TOOLS/cmake";tar xf "$SRC/cmake.tar.gz" -C "$TOOLS/cmake" --strip-components 1; }
[ -d "$DIST/include/boost" ] || { echo "unpacking Boost headers"; mkdir -p "$DIST/include"; tar xf "$SRC/boost.tar.xz" -C "$DIST/include" --strip-components 1 "boost-$BOOST/boost"; }
CM="$TOOLS/cmake/CMake.app/Contents/bin/cmake"

if [ ! -f "$DIST/lib/libssl.a" ]; then
  echo "building OpenSSL $SSL"
  ( cd "$WORK/ssl"
    ./Configure darwin64-arm64-cc no-shared no-tests no-apps no-docs no-legacy no-engine no-module \
      --prefix="$DIST" --openssldir=/private/etc/ssl --libdir=lib \
      -isysroot "$SDK" -mmacosx-version-min=26.0 >/dev/null
    make -j"$JOBS" build_libs >/dev/null 2>&1
    make install_dev >/dev/null )
fi

# Boost.JSON (used by the WebTorrent tracker code) needs the one compiled part of Boost.Charconv.
if [ ! -f "$DIST/lib/libboost_charconv.a" ]; then
  mkdir -p "$WORK/charconv"
  tar xf "$SRC/boost.tar.xz" -C "$WORK/charconv" --strip-components 3 "boost-$BOOST/libs/charconv/src"
  ( cd "$WORK/charconv/src"
    xcrun clang++ -c -O3 -std=c++20 -arch arm64 -isysroot "$SDK" -mmacosx-version-min=26.0 \
      -DBOOST_CHARCONV_SOURCE -I"$DIST/include" -I"$WORK/charconv" from_chars.cpp to_chars.cpp
    xcrun libtool -static -o "$DIST/lib/libboost_charconv.a" from_chars.o to_chars.o )
fi

echo "building libtorrent $LT"
"$CM" -S "$WORK/lt" -B "$WORK/lt-build" -G "Unix Makefiles" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_CXX_STANDARD=20 -DCMAKE_CXX_FLAGS="-O3" \
  -DBUILD_SHARED_LIBS=OFF -Dstatic_runtime=OFF -Dencryption=ON -Ddeprecated-functions=OFF \
  -Dbuild_tests=OFF -Dbuild_examples=OFF -Dbuild_tools=OFF -Dpython-bindings=OFF \
  -DBoost_INCLUDE_DIR="$DIST/include" -DBOOST_ROOT="$DIST" -DBoost_NO_BOOST_CMAKE=ON \
  -DOPENSSL_ROOT_DIR="$DIST" -DOPENSSL_USE_STATIC_LIBS=TRUE \
  -DCMAKE_INSTALL_PREFIX="$DIST" >"$WORK/cmake.log" 2>&1 || { tail -40 "$WORK/cmake.log"; exit 1; }
"$CM" --build "$WORK/lt-build" -j"$JOBS" >"$WORK/make.log" 2>&1 || { grep -E 'error|Error' "$WORK/make.log" | head -30; exit 1; }
"$CM" --install "$WORK/lt-build" >/dev/null
echo "done:"; ls -la "$DIST/lib"/*.a

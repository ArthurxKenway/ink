#!/usr/bin/env bash
# Puts the Android builds of Ink's two helper programs where the APK packs them.
# Android only runs programs that were installed with the app, from its native library
# folder, which is why they are named like libraries (lib*.so).
#
#   TorrServer (GPL-3.0)            https://github.com/YouROK/TorrServer   torrent streaming
#   aria2      (GPL-2.0-or-later)   https://github.com/aria2/aria2         downloads
#
# aria2 publishes an Android build for arm64 only, so x86_64 (emulators) goes without it.
set -euo pipefail
cd "$(dirname "$0")/.."
libs=android/app/src/main/jniLibs
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() { # url sha256 destination
  if [ -f "$3" ] && echo "$2 *$3" | sha256sum -c --status -; then echo "have $3"; return; fi
  mkdir -p "$(dirname "$3")"
  curl -fsSL "$1" -o "$tmp/file"
  echo "$2 *$tmp/file" | sha256sum -c --quiet -
  mv "$tmp/file" "$3"
  echo "got  $3"
}

ts=https://github.com/YouROK/TorrServer/releases/download/MatriX.152
fetch "$ts/TorrServer-android-arm64" 168045641261c30cef6ce035ad0d14cda74b143f242f844a0733b04680401522 "$libs/arm64-v8a/libtorrserver.so"
fetch "$ts/TorrServer-android-amd64" f57e5b4df291cb6c66e669818350388b71c90ca5429e23b002bda5d921ef4810 "$libs/x86_64/libtorrserver.so"

# aria2 publishes no checksums; this one was taken from its release zip on 2026-12-24.
fetch https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-aarch64-linux-android-build1.zip a22d18b621f06025926f581875b094e89899fda123a7d2286fe5841e1b4e13a1 build/android-engines/aria2.zip
unzip -p build/android-engines/aria2.zip '*/aria2c' > "$tmp/aria2c"
mv "$tmp/aria2c" "$libs/arm64-v8a/libaria2c.so"
echo "got  $libs/arm64-v8a/libaria2c.so"

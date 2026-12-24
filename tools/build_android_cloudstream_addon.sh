#!/usr/bin/env bash
# Makes ink-cloudstream-android.jar: the optional Cloudstream add-on (GPL-3.0), converted
# for Android. It is its own download, never part of the APK; you add it in Ink under
# Settings → Cloudstream. Needs JAVA_HOME and ANDROID_HOME.
#
#   tools/build_android_cloudstream_addon.sh out/ink-cloudstream-android.jar
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:?Say where to write the jar}
jar=bridge/addons/cloudstream/build/libs/ink-cloudstream.jar
bridge=bridge/build/libs/ink-bridge.jar
for f in "$jar" "$bridge"; do [ -f "$f" ] || { echo "Build $f first (./gradlew shadowJar)"; exit 1; }; done
newest() { ls -d "$1"/* | sort -V | tail -1; }
d8jar=$(newest "$ANDROID_HOME/build-tools")/lib/d8.jar
platform=$(newest "$ANDROID_HOME/platforms")/android.jar
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

"$JAVA_HOME/bin/java" -Xmx2g -cp "$d8jar" com.android.tools.r8.D8 --release --min-api 26 \
  --lib "$platform" --classpath "$bridge" --output "$tmp" "$jar" 2> "$tmp/d8.log" || { tail -40 "$tmp/d8.log"; exit 1; }
# The service files the bridge finds the add-on by, and the licences, go in unchanged.
mkdir -p "$(dirname "$out")"
"$JAVA_HOME/bin/java" tools/PackAddon.java "$jar" "$tmp" "$out"
echo "made $out"

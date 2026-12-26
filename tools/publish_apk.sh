#!/usr/bin/env bash
# Hands an APK built and signed on this computer to the Release workflow, for when GitHub
# doesn't have the signing key. Run it before pushing the new version to main:
#
#   tools/publish_apk.sh dist/Ink-1.3.1-android-arm64.apk [dist/ink-cloudstream-android.jar]
#
# The files go to the `apk` branch, which only ever holds the last ones (no history).
set -euo pipefail
cd "$(dirname "$0")/.."
apk=${1:?Say which APK}
version=$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' pubspec.yaml)
name="Ink-$version-android-arm64.apk"
[ "$(basename "$apk")" = "$name" ] || { echo "pubspec.yaml says $version, so the APK should be $name"; exit 1; }

index=$(mktemp -u)
trap 'rm -f "$index"' EXIT
export GIT_INDEX_FILE="$index"
add() { git update-index --add --cacheinfo "100644,$(git hash-object -w --no-filters "$1"),$2"; }
add "$apk" "$name"
sum=$(sha256sum "$apk" | cut -d' ' -f1)
git update-index --add --cacheinfo "100644,$(printf '%s  %s\n' "$sum" "$name" | git hash-object -w --stdin),$name.sha256"
[ $# -lt 2 ] || add "$2" "$(basename "$2")"
commit=$(git commit-tree "$(git write-tree)" -m "Android files for $version")
git push --force origin "$commit:refs/heads/apk"

#!/bin/sh
# Downloads the latest Ink for Linux and installs it, with mpv and Java if missing.
#   curl -fsSL https://arthurxkenway.github.io/ink/install.sh | sh
# Pass options through with:  ... | sh -s -- --yes
set -e
repo="${INK_REPO:-ArthurxKenway/ink}"
url="https://github.com/$repo/releases/latest/download/Ink-linux-x64.tar.gz"
case "$(uname -m)" in x86_64|amd64) ;; *) echo "Ink for Linux is built for 64-bit Intel/AMD (x86_64) only."; exit 1 ;; esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
echo "Downloading Ink..."
if command -v curl >/dev/null 2>&1; then curl -fL --progress-bar "$url" -o "$tmp/ink.tar.gz"
elif command -v wget >/dev/null 2>&1; then wget -q --show-progress "$url" -O "$tmp/ink.tar.gz"
else echo "Install curl or wget first."; exit 1; fi
tar -xzf "$tmp/ink.tar.gz" -C "$tmp"
dir=$(find "$tmp" -maxdepth 1 -type d -name 'Ink-*-linux-x64' | head -n 1)
[ -n "$dir" ] || { echo "The download didn't contain Ink."; exit 1; }
sh "$dir/install.sh" "$@"

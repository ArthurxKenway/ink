#!/usr/bin/env bash
# Builds Ink and installs it as an Arch package. Run from the unzipped folder:
#   bash install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/ink"
[ -d "$src" ] || src="$(cd "$here/../.." && pwd)"   # also works from ink/packaging/arch

echo "==> Installing build tools (needs your password)"
sudo pacman -S --needed --noconfirm base-devel clang cmake ninja pkgconf gtk3 mpv git jre17-openjdk

# Flutter: use the one on PATH, else fetch the version Ink is built with into ~/.local/share.
flutter_dir="$HOME/.local/share/ink-flutter"
if ! command -v flutter >/dev/null; then
  if [ ! -x "$flutter_dir/bin/flutter" ]; then
    echo "==> Downloading Flutter 3.47.8 (about 1 GB, once)"
    git clone --depth 1 --branch 3.47.8 https://github.com/flutter/flutter.git "$flutter_dir"
  fi
  export PATH="$flutter_dir/bin:$PATH"
fi
flutter --version

echo "==> Building Ink (first build takes a few minutes)"
cd "$src/packaging/arch"
makepkg -si --noconfirm

echo
echo "Done. Start Ink from your app menu or run: ink"

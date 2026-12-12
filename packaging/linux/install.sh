#!/bin/sh
# Installs Ink for this user: the app goes to ~/.local/opt/ink, a launcher to
# ~/.local/bin/ink and a menu entry to ~/.local/share/applications.
#   ./install.sh            install or update
#   ./install.sh --remove   uninstall (your library in ~/.local/share/app.ink stays)
set -e
here=$(cd "$(dirname "$0")" && pwd)
dest="$HOME/.local/opt/ink"
bin="$HOME/.local/bin"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
icons="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps"

if [ "$1" = "--remove" ]; then
  rm -rf "$dest" "$bin/ink" "$apps/app.ink.desktop" "$icons/app.ink.png"
  echo "Ink is uninstalled. Your library and settings are still in ~/.local/share/app.ink."
  exit 0
fi

rm -rf "$dest"
mkdir -p "$dest" "$bin" "$apps" "$icons"
cp -a "$here/ink/." "$dest/"
ln -sf "$dest/ink" "$bin/ink"
cp "$here/app.ink.png" "$icons/app.ink.png"
sed "s|^Exec=.*|Exec=$dest/ink %U|" "$here/app.ink.desktop" > "$apps/app.ink.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$apps" >/dev/null 2>&1 || true

echo "Ink is installed. Open it from your app menu, or run: ink"
missing=""
command -v java >/dev/null || missing="$missing java (17 or newer, for anime extensions)"
ldconfig -p 2>/dev/null | grep -q libmpv || missing="$missing mpv/libmpv (for video)"
[ -n "$missing" ] && echo "Also install:$missing"
exit 0

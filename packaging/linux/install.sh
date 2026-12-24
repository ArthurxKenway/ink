#!/bin/sh
# Installs Ink for this user, with everything it needs.
#
#   ./install.sh            install or update (asks before installing system packages)
#   ./install.sh --yes      same, without asking
#   ./install.sh --update   replace the app only, asking nothing (Ink's own updates)
#   ./install.sh --remove   uninstall (your library in ~/.local/share/app.ink stays)
#
# The app goes to ~/.local/opt/ink, a launcher to ~/.local/bin/ink and a menu
# entry to ~/.local/share/applications. Ink plays video with mpv and runs anime
# extensions with Java 17+ and downloads with aria2; if they're missing, this installs them with your
# package manager (apt, dnf, pacman or zypper).
set -e
here=$(cd "$(dirname "$0")" && pwd)
dest="${INK_DEST:-$HOME/.local/opt/ink}"
bin="$HOME/.local/bin"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
apps="$data/applications"
icons="$data/icons/hicolor/512x512/apps"

yes=0
remove=0
launch=1
update=0
for a in "$@"; do
  case "$a" in
    -y|--yes) yes=1 ;;
    --remove|--uninstall) remove=1 ;;
    --no-launch) launch=0 ;;
    --update) update=1 ;;
  esac
done

say() { printf '%s\n' "$*"; }

# Questions come from the keyboard even when this script is piped into sh.
if [ ! -t 0 ] && (exec </dev/tty) 2>/dev/null; then exec </dev/tty; fi
ask() {
  # ask "Question?" -> yes unless answered no. Yes when there's no one to ask.
  [ "$yes" = 1 ] && return 0
  [ -t 0 ] || return 0
  printf '%s [Y/n] ' "$1"
  read -r reply || return 0
  case "$reply" in [nN]*) return 1 ;; *) return 0 ;; esac
}

if [ "$remove" = 1 ]; then
  rm -rf "$dest" "$bin/ink" "$apps/app.ink.desktop" "$icons/app.ink.png"
  say "Ink is uninstalled. Your library and settings are still in $data/app.ink."
  exit 0
fi

# ------------------------------------------------------------------ the app
[ -f "$here/ink/ink" ] || { say "Run this from the folder you unpacked Ink into."; exit 1; }
# Copied next to the old one first, so a full disk or a lost power cord can't leave half an app.
rm -rf "$dest.new" "$dest.old"
mkdir -p "$dest.new" "$bin" "$apps" "$icons"
cp -a "$here/ink/." "$dest.new/"
chmod +x "$dest.new/ink"
# Tells Ink it may update itself.
version=$(basename "$here" | sed -n 's/^Ink-\(.*\)-linux-x64$/\1/p')
printf 'ink-install %s\n' "$version" > "$dest.new/.ink-install"
if [ -e "$dest" ]; then mv "$dest" "$dest.old"; fi
mv "$dest.new" "$dest" || { [ -e "$dest.old" ] && mv "$dest.old" "$dest"; exit 1; }
rm -rf "$dest.old"
ln -sf "$dest/ink" "$bin/ink"
cp "$here/app.ink.png" "$icons/app.ink.png"
sed "s|^Exec=.*|Exec=$dest/ink %U|" "$here/app.ink.desktop" > "$apps/app.ink.desktop"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$apps" >/dev/null 2>&1 || true
say "Ink is installed in $dest."
[ "$update" = 1 ] && exit 0

# ------------------------------------------------------------------ what it needs
# Libraries Ink and its plugins load that this system can't find.
missing_libs() {
  command -v ldd >/dev/null 2>&1 || return 0
  # Checked through the app itself, so libraries it carries in lib/ are found;
  # libjvm comes from Java when anime extensions start, not at launch.
  ldd "$dest/ink" 2>/dev/null | sed -n 's/^[[:space:]]*\([^ ]*\) => not found.*/\1/p' | grep -v '^libjvm' | sort -u
}
has_gtk() { ! missing_libs | grep -q 'libgtk-3'; }
has_libmpv() {
  for d in /usr/lib /usr/lib64 /usr/local/lib /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu; do
    ls "$d"/libmpv.so.2* "$d"/libmpv.so.1* >/dev/null 2>&1 && return 0
  done
  { ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null; } | grep -q 'libmpv\.so'
}
has_java() {
  command -v java >/dev/null 2>&1 || return 1
  v=$(java -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -n 1)
  [ -n "$v" ] && [ "$v" -ge 17 ]
}

need=""
has_gtk || need="$need gtk"
has_libmpv || need="$need mpv"
has_java || need="$need java"
command -v aria2c >/dev/null 2>&1 || need="$need aria2"

if [ -n "$need" ]; then
  pm=""
  for p in apt-get dnf zypper pacman; do command -v "$p" >/dev/null 2>&1 && { pm=$p; break; }; done
  pkgs=""
  case "$pm" in
    apt-get)
      case "$need" in *aria2*) pkgs="$pkgs aria2" ;; esac
      case "$need" in *gtk*)
        if apt-cache show libgtk-3-0t64 >/dev/null 2>&1; then pkgs="$pkgs libgtk-3-0t64"; else pkgs="$pkgs libgtk-3-0"; fi ;;
      esac
      case "$need" in *mpv*)
        if apt-cache show libmpv2 >/dev/null 2>&1; then pkgs="$pkgs libmpv2"; else pkgs="$pkgs libmpv1"; fi ;;
      esac
      case "$need" in *java*)
        for j in openjdk-25-jre-headless openjdk-21-jre-headless openjdk-17-jre-headless; do
          if apt-cache show "$j" >/dev/null 2>&1; then pkgs="$pkgs $j"; break; fi
        done ;;
      esac ;;
    dnf)
      case "$need" in *aria2*) pkgs="$pkgs aria2" ;; esac
      case "$need" in *gtk*) pkgs="$pkgs gtk3" ;; esac
      case "$need" in *mpv*) pkgs="$pkgs mpv-libs" ;; esac
      case "$need" in *java*)
        # Each Fedora carries one or two Java versions; take the first it has.
        for j in java-25-openjdk-headless java-21-openjdk-headless java-latest-openjdk-headless java-17-openjdk-headless; do
          if dnf -q list --available "$j" >/dev/null 2>&1 || rpm -q "$j" >/dev/null 2>&1; then pkgs="$pkgs $j"; break; fi
        done ;;
      esac ;;
    zypper)
      case "$need" in *aria2*) pkgs="$pkgs aria2" ;; esac
      case "$need" in *gtk*) pkgs="$pkgs libgtk-3-0" ;; esac
      case "$need" in *mpv*) pkgs="$pkgs libmpv2" ;; esac
      case "$need" in *java*)
        for j in java-25-openjdk-headless java-21-openjdk-headless java-17-openjdk-headless; do
          if zypper -q info "$j" 2>/dev/null | grep -q "^Name *: *$j"; then pkgs="$pkgs $j"; break; fi
        done ;;
      esac ;;
    pacman)
      case "$need" in *aria2*) pkgs="$pkgs aria2" ;; esac
      case "$need" in *gtk*) pkgs="$pkgs gtk3" ;; esac
      case "$need" in *mpv*) pkgs="$pkgs mpv" ;; esac
      case "$need" in *java*) pkgs="$pkgs jre-openjdk-headless" ;; esac ;;
  esac

  what=""
  case "$need" in *gtk*) what="GTK 3 (for its window)" ;; esac
  case "$need" in *mpv*) what="${what:+$what, }mpv (to play video)" ;; esac
  case "$need" in *java*) what="${what:+$what, }Java (for anime extensions)" ;; esac
  case "$need" in *aria2*) what="${what:+$what, }aria2 (for downloads)" ;; esac

  if [ -z "$pm" ]; then
    say "Ink also needs $what. Install them with your package manager: libmpv, and Java 17 or newer."
  elif ask "Ink also needs $what. Install them now?"; then
    if [ "$(id -u)" = 0 ]; then sudo=""
    elif command -v sudo >/dev/null 2>&1; then sudo="sudo"; say "Your password may be asked for, to install system packages."
    elif command -v pkexec >/dev/null 2>&1; then sudo="pkexec"
    else sudo=""; fi
    ok=1
    # shellcheck disable=SC2086
    case "$pm" in
      apt-get)
        $sudo apt-get update -qq || true
        $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y $pkgs || ok=0 ;;
      dnf)     $sudo dnf install -y $pkgs || ok=0 ;;
      zypper)  $sudo zypper --non-interactive install $pkgs || ok=0 ;;
      pacman)  $sudo pacman -S --needed --noconfirm $pkgs || ok=0 ;;
    esac
    if [ "$ok" = 1 ]; then say "Installed:$pkgs"; else say "Installing$pkgs didn't finish. Install them yourself, then open Ink."; fi
  else
    say "Skipped. Install them later with your package manager:$pkgs"
  fi
fi

# ------------------------------------------------------------------ can it run here?
left=$(missing_libs | grep -v 'libmpv' || true)
if [ -n "$left" ]; then
  say "Ink may not start: this system is missing $(echo $left | tr '\n' ' ')"
fi
glibc=$(ldd --version 2>/dev/null | head -n 1 | sed -n 's/.* \([0-9][0-9]*\.[0-9][0-9]*\)$/\1/p')
if [ -n "$glibc" ]; then
  major=${glibc%%.*}; minor=${glibc#*.}
  if [ "$major" -lt 2 ] || { [ "$major" = 2 ] && [ "$minor" -lt 39 ]; }; then
    say "Note: this Linux has glibc $glibc; Ink needs 2.39 or newer (Ubuntu 24.04, Debian 13, Fedora 40 or later)."
  fi
fi

case ":$PATH:" in
  *":$bin:"*) ;;
  *)
    profile="$HOME/.profile"
    if ! grep -qs 'local/bin' "$profile"; then
      printf '\n# Added by the Ink installer\n[ -d "$HOME/.local/bin" ] && PATH="$HOME/.local/bin:$PATH"\n' >> "$profile"
    fi
    say "The 'ink' command works in new terminals after you log in again; until then run $dest/ink." ;;
esac

say "Done. Open Ink from your app menu, or run: ink"
if [ "$launch" = 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && ask "Open Ink now?"; then
  nohup "$dest/ink" >/dev/null 2>&1 &
fi
exit 0

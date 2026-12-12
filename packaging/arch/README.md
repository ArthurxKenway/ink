# Ink on Arch Linux

Flutter builds Linux apps only on Linux, so build this on your Arch machine
(or in WSL with Arch).

1. Install the build tools and Flutter:

       sudo pacman -S --needed base-devel clang cmake ninja pkgconf gtk3 mpv git jre17-openjdk
       (install.sh fetches Flutter for you if it is missing)

2. Copy the whole `ink` folder (or unpack `ink-linux-src.tar.gz`), then:

       cd ink/packaging/arch
       makepkg -si

3. Start it from your app menu, or run `ink`.

Your list and settings live in `~/.local/share/app.ink/`. Games: Ink finds Steam
(normal and Flatpak) and Epic games installed through Heroic.

# Streaming engine

Ink plays torrent results from Stremio addons through TorrServer, a separate
open-source program it starts in the background on 127.0.0.1:8090.

Put the TorrServer build for each platform you ship in this folder:

- Windows: `TorrServer-windows-amd64.exe`
- Linux:   `TorrServer-linux-amd64` (or `-arm64`)
- macOS:   `TorrServer-darwin-amd64` / `-arm64`

The Windows and Linux builds copy this folder next to the app (`<app>/engine/`).
Ink finds any `TorrServer*` file there; without one, the engine shows as
"Not included" in Settings and torrent streams stay unplayable.

TorrServer is licensed under GPL-3.0. It runs as a separate program, but if you
distribute it with Ink, include its license and a link to its source code.

## Included here

- `TorrServer-windows-amd64.exe`: TorrServer MatriX.152, from
  https://github.com/YouROK/TorrServer/releases/tag/MatriX.152
  (SHA-256 aaedd084184a25356f2c2b8aaaff411a3106f63919c8ff3203dd4b52a12b3d74)
- `TorrServer-LICENSE.txt`: its licence (GPL-3.0). Source: https://github.com/YouROK/TorrServer

Ink starts it with `--ip 127.0.0.1` so only this computer can reach it.

## Download engine

Ink's Downloads (links, magnet links, .torrent files) use aria2. Put `aria2c.exe`
(Windows) or `aria2c` (Linux, macOS) in this folder. Ink starts it on
127.0.0.1:6800 with a random RPC secret, so only Ink can control it, and it
stops by itself if Ink goes away. aria2 is GPL-2.0-or-later: include its licence
and a link to its source (https://github.com/aria2/aria2) when you ship it.

## Included here (download engine)

- `aria2c.exe`: aria2 1.37.0 (win-64bit-build1), from
  https://github.com/aria2/aria2/releases/tag/release-1.37.0
- `aria2-COPYING.txt` (GPL-2.0) and `aria2-LICENSE.OpenSSL.txt`: its licences.

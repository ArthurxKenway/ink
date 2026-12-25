# The PC games engine

This module is the Android side of [Winlator](https://github.com/brunodev85/winlator) 11.3 by BrunoSX,
from the source at https://github.com/brunodev85/winlator-app, commit `d8a1a25`, with the later fixes
`2648e01`, `f40afb8` and `8aa63f2`. It is under the GNU LGPL 2.1 (see `LICENSE`), and so are the changes
made to it here. The files in `src/main/jniLibs` are Winlator's own builds of PulseAudio, FluidSynth,
GLib and the libraries they need, each under its own licence, except `libinkld.so`: that is the dynamic
loader of glibc 2.39 (LGPL 2.1) from Winlator 11.3's `rootfs.tzst`, with the paths in it changed as below.

The rest of the engine (Wine, box64, DXVK, VKD3D, Turnip and others) isn't part of Ink. Ink downloads
Winlator's own release from its GitHub page the first time PC games are set up, checks it, and unpacks it.

## What was changed

- `src/main/java/app/ink/pc` and `src/main/cpp/inkexec` are Ink's.
- Winlator's own screens for containers, shortcuts, settings and files are gone; Ink has its own. The
  drawer over a running game became `GameMenu`, the loading dialog `LaunchScreen`.
- The engine's files are read from Ink's storage (`EngineAssets`) instead of the APK.
- Fixed paths: Winlator's programs expect `/data/data/com.winlator/`. `EnginePaths` swaps in Ink's folder,
  padded to the same length, while files are unpacked.
- Android 10 and later refuse to run a program an app unpacked itself. Programs are started through
  `libinkld.so`, which came with the APK, and `libinkexec.so` makes them start each other the same way.
- It also refuses to make a program's code executable once it was changed in memory, which Wine does
  with every DLL. `libinkexec.so` moves such code to memory without a file behind it and tries again.
  (The engine's glibc has a workaround of its own, but that keeps only the code up to the first zero.)
- Native addresses are no longer checked with `> 0`, and Android's marking of them is turned off: marked
  ones look negative, which cut off every connection to the Vulkan renderer. One failed connection no
  longer ends the others.
- The game runs in a process of its own (`:pc`), which ends with it.
- Small fixes for a current compiler, Android version and Gradle.

To replace this module with your own build, change it here and build Ink as in the project's README.

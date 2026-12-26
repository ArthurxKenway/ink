# Releasing Ink for Android

Ink for Android is one APK for 64-bit phones (arm64) with Android 8 or newer. It isn't on Google Play:
people download it from GitHub Releases, and Ink then offers later versions itself.

## 1. Make your signing key (once)

Android only installs an update signed with the same key as the copy on the phone. **Keep the file and
its password safe: if you lose them, everyone has to uninstall Ink and lose their library to get a newer version.**

Run this in PowerShell. It asks for a password and a name (the name can be anything, "Ink" is fine):

```powershell
& "$env:JAVA_HOME\bin\keytool.exe" -genkeypair -v -keystore "$HOME\ink-release.jks" -alias ink -keyalg RSA -keysize 4096 -validity 10000
```

## 2. Build a signed APK on this computer

Create `android/key.properties` (git ignores it) with forward slashes in the path:

```properties
storeFile=C:/Users/<you>/ink-release.jks
storePassword=<password>
keyAlias=ink
keyPassword=<password>
```

Then, from the `ink` folder:

```powershell
bash tools/fetch_android_engines.sh
flutter build apk --release --target-platform android-arm64
```

The APK is `build/app/outputs/flutter-apk/app-release.apk`. Without `key.properties` it is signed with
this computer's debug key: fine for trying Ink, but a properly signed version can't install over it.

If the project's path has a space in it, build from a drive letter instead (`subst W: "E:\old lap data\old laptop files"`).

## 3. Let GitHub build it

The Release workflow builds the APK along with the Windows and Linux versions when the version in
`pubspec.yaml` changes. It needs these repository secrets (Settings → Secrets and variables → Actions):

| Secret | Value |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | the key file as text (command below copies it) |
| `ANDROID_KEYSTORE_PASSWORD` | its password |
| `ANDROID_KEY_ALIAS` | `ink` |
| `ANDROID_KEY_PASSWORD` | the key's password (the same one, unless you chose another) |

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\ink-release.jks")) | Set-Clipboard
```

Without them, build the APK on the computer that has the key (step 2) and hand it over before
pushing the new version. The workflow then puts it in the release:

```powershell
bash tools/publish_apk.sh dist/Ink-<version>-android-arm64.apk
```

Without either, the release still goes out, only without an APK.

**Releases from 1.3.1 on are signed with this computer's debug key**, `~/.android/debug.keystore`,
because the copies already on phones are. Keep a backup of that file: it is the signing key now.
Changing to another key means everyone uninstalls Ink first.

The number after `+` in the version (`1.1.0+16`) must go up with every release: Android refuses an update with a lower one.

## What's in a release

- `Ink-<version>-android-arm64.apk` and its `.sha256`: what Ink's own updater looks for.
- `Ink-android-arm64.apk`: the same file, under a name that never changes.
- `ink-cloudstream-android.jar`: the optional Cloudstream add-on (GPL-3.0), kept separate from Ink.

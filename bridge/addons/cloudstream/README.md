# ink-cloudstream

An optional add-on for [ink-bridge](../../README.md) that runs **Cloudstream plugins** (`.cs3`):
movies, series and anime from the repositories the user adds in
Settings → Anime extensions → Cloudstream repositories.

**License: GPL-3.0-or-later** ([LICENSE](LICENSE), [NOTICE.md](NOTICE.md)). It links the GPL-3.0
Cloudstream library, so it is built and distributed as its own jar, separately from ink-bridge
and Ink. ink-bridge only talks to it through the generic add-on interface
(`app.ink.bridge.spi.BridgeAddon`) and works the same without it.

## Build

```powershell
cd bridge\addons\cloudstream
..\..\gradlew.bat -p . shadowJar
```

The output is `build\libs\ink-cloudstream.jar` (about 20 MB). The build pulls the Cloudstream library from JitPack
(`com.github.recloudstream.cloudstream:library-jvm`), androidx.annotation from Google's Maven
repository, and the rest from Maven Central. It compiles against ink-bridge through a composite build (`includeBuild("../..")`).

## Install

Put `ink-cloudstream.jar` in an `addons` folder next to `ink-bridge.jar` or in `<bridge data dir>\addons`. You can also
list it in `INK_BRIDGE_ADDONS`. Then restart the bridge. `GET /health` lists it under `addons`.

## How it works

- **Install**: `POST /extensions/install` with `"type": "cloudstream"` and `apkUrl` set to the `.cs3` URL
  downloads the plugin and reads `manifest.json` (`pluginClassName`, `version`). It converts `classes.dex`
  to a jar with the bridge's dex2jar and loads it with a class loader on top of the add-on's.
  Then it instantiates the plugin and calls `load(context)`, which is how plugins `registerMainAPI(...)`
  and `registerExtractorAPI(...)`.
- **Sources**: each registered `MainAPI` becomes an anime source in `GET /extensions` (pkg `cs3:<internalName>`),
  with an id derived from the plugin and provider name. Its `/sources/{id}/…` calls answer in Aniyomi's shapes:
  - `popular` / `latest` come from the first and second main page sections.
  - `search` calls `search(query, page)`.
  - `details` and `episodes` come from `load(url)`. A movie is one episode. Dub and sub lists of an anime are labelled.
    Seasons are numbered in order.
  - `videos` calls `loadLinks`. Each link becomes a video with its Referer and headers, plus the provider's subtitles.
    Torrent and magnet links are left out.
- **Network**: plugins use the library's shared `app` client (NiceHttp/OkHttp). The add-on adds timeouts and the bridge's
  User-Agent. It also adds a check that reports Cloudflare-style bot checks as `kind: "cloudflare"`. Nothing tries
  to get past them, and `WebViewResolver` on the JVM does nothing.

## Not supported

- Plugin settings screens (`openSettings`), `requiresResources` plugins (Android resources), and other
  classes of the Cloudstream Android app (`AcraApplication` keys, `CommonActivity`, UI). A plugin that uses them
  fails to load or fails at call time with a message naming the missing class.
- Torrents, `CustomMedia`, sync/tracker metadata, plugin-defined video click actions.
- The bridge's Private DNS and Split connection start settings don't apply to plugin requests yet.

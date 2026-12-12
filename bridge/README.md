# ink-bridge

The JVM sidecar that lets Ink run **Aniyomi anime extensions** (Android APKs) on
Windows. Ink starts it, waits for its ready line, and talks to it over HTTP on
`127.0.0.1`. The protocol is specified in [`../docs/ANIYOMI_BRIDGE.md`](../docs/ANIYOMI_BRIDGE.md)
and spoken by [`../lib/anime/aniyomi.dart`](../lib/anime/aniyomi.dart).

## Requirements

- A **JDK 17 or newer** to build (for example [Eclipse Temurin 17](https://adoptium.net/temurin/releases/?version=17)).
  Install it and either put `java` on `PATH` or set `JAVA_HOME`.
- A JRE 17+ to run. If Ink ships a trimmed runtime (`jlink`), it must include at least
  `java.base, java.logging, java.naming, java.net.http, java.sql, java.xml, jdk.httpserver,
  jdk.zipfs, jdk.crypto.ec, jdk.unsupported`. `jdk.httpserver` serves the API and
  `jdk.zipfs` is what dex2jar writes the converted JAR with.

## Build

```powershell
cd bridge
.\gradlew.bat shadowJar
```

Output: `build\libs\ink-bridge.jar` (one fat jar). For Ink to find it on its own,
copy it to `<Ink install dir>\bridge\ink-bridge.jar`, or point Settings → Anime
extensions at it.

The Gradle wrapper (9.7.1) downloads Gradle on first run; its jar's SHA-256 was
checked against the one Gradle publishes, and the distribution checksum is pinned in
`gradle/wrapper/gradle-wrapper.properties`.

## Run

```powershell
$env:INK_BRIDGE_TOKEN = "some-secret"
java -jar build\libs\ink-bridge.jar --port 0 --data "$env:TEMP\ink-bridge-data"
# INK_BRIDGE_LISTENING http://127.0.0.1:54321
```

- `--port 0` picks a free port; only `127.0.0.1` is bound.
- `INK_BRIDGE_TOKEN` is required; every request must send it as `X-Ink-Token` (else 401).
- Only the ready line goes to stdout; logs go to stderr (Ink shows both in its bridge log).
- The bridge exits when its stdin is closed, so it never outlives Ink. Set
  `INK_BRIDGE_IGNORE_STDIN=1` to run it detached.
- `INK_BRIDGE_VERBOSE=1` logs HTTP headers, extension debug logs and stack traces.
- `INK_BRIDGE_USER_AGENT` overrides the default User-Agent.
- `INK_BRIDGE_DOH=cloudflare|google` resolves every extension request with DNS-over-HTTPS (OkHttp `DnsOverHttps`, bootstrapped by IP). Ink sets it from Settings → Network → Private DNS.
- `INK_BRIDGE_SPLIT_TLS=1` sends the first 2 KB of every connection in 8-byte TCP segments (TCP_NODELAY), so filters that read the site name from the TLS ClientHello miss it. Ink sets it from Settings → Network → Split connection start.

Data dir layout: `extensions/<pkg>/` (APK, converted JAR, `extension.json`, icon),
`prefs/source_<id>.json` (extension settings), `files/cookies.json`, `cache/`.

## End-to-end test

```powershell
.\test\e2e.ps1 -RepoUrl https://<your repo>/index.min.json
.\test\e2e.ps1 -RepoUrl https://<your repo>/index.min.json -Pkg eu.kanade.tachiyomi.animeextension.en.something
```

It starts the jar the way Ink does, checks the token and `/health`, installs one
extension from the repository (the first non-NSFW one in `-Lang`, default `en`, unless
`-Pkg` is given), then calls filters, a filtered browse (first Select or Group option changed, empty query), preferences, **popular → details → episodes →
videos**, uninstalls, and prints a PASS/FAIL table. Exit code 0 means every required
step passed. Bridge stderr is saved to `test\out\bridge-stderr.log`.

## Verified

Built with Gradle 9.7.1 on JDK 27, and run with `test\e2e.ps1` against
`https://raw.githubusercontent.com/yuzono/anime-repo/repo/index.min.json` (2026-12-09):

| Extension | Lib | Result |
|---|---|---|
| AnimeGG | 14 | all steps pass; 3 videos (mp4) with merged headers |
| KissKH | 16 | all steps pass; HLS video with User-Agent/Referer/Origin |
| UniqueStream | 16 | all steps pass; videos go through the extension's own local proxy (NanoHTTPD) |
| Anikoto | 16 | all steps pass; 28 videos from several hosters |
| haho.moe | 16 | all steps pass (needed the CookieManager shim) |
| AniList | 16 | up to episodes; it is a tracker, videos correctly report the extension's own "not a streaming service" error |
| AnimeTake | 16 | up to episodes; the video page is behind Cloudflare, reported as `kind: "cloudflare"` |
| Wcofun | 16 | up to episodes; the extension itself reports "No iframe found" on the site's page |

## How it works

Aniyomi extensions are Kotlin compiled to Dalvik bytecode against
[extensions-lib](https://github.com/aniyomiorg/extensions-lib), a stub API that the
Aniyomi app implements at runtime. The bridge plays the app's part, using the
technique [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server) uses for
Mihon manga extensions:

1. **Install** downloads the APK and reads `AndroidManifest.xml` with apk-parser:
   it must declare the `tachiyomi.animeextension` feature, and the
   `tachiyomi.animeextension.class` (or `.factory`) and `.nsfw` metadata give the
   entry classes. The extensions-lib version comes from `versionName` (`14.5` → 14).
2. **dex2jar** converts every `classes*.dex` in the APK into one JVM JAR, computing
   stack map frames (Dalvik code has none, and the JVM verifier rejects the classes without them).
3. The JAR is loaded with a **child-first class loader** whose parent holds the
   runtime the extension expects (parent-first for those shared packages so types
   match on both sides):
   - Aniyomi's `source-api` (`eu.kanade.tachiyomi.animesource.*`) and network layer
     (`eu.kanade.tachiyomi.network.*`: `NetworkHelper`, `GET`/`POST`, `awaitSuccess`,
     rate limiting, …), taken from the Aniyomi app so that every extensions-lib
     version from 12 to 17 links (Aniyomi keeps the old signatures for that).
   - The libraries the app provides: OkHttp 5, Okio, Jsoup, RxJava 1, kotlinx
     coroutines and serialization, Injekt, NanoHTTPD, org.json.
   - An **Android compatibility layer**: `Context`/`Application`, a JSON-file-backed
     `SharedPreferences`, `android.util.Base64` (Android flag semantics), `Log`,
     `android.net.Uri`, `LruCache`, `Handler`/`Looper`, `Toast`, `Build`, `SystemClock`,
     `android.webkit.CookieManager` (backed by the bridge's cookie jar, no WebView), and a
     headless `androidx.preference` (`ListPreference`, `MultiSelectListPreference`,
     `SwitchPreferenceCompat`, `CheckBoxPreference`, `EditTextPreference`,
     `PreferenceScreen`), plus `app.cash.quickjs.QuickJs` backed by Rhino.
4. `Injekt` is seeded with `Application`, `Json`, `NetworkHelper` and
   `JavaScriptEngine`, which is how extensions obtain them. There is one
   `NetworkHelper` per data dir, with a persistent cookie jar.
5. Calls are dispatched to the source: `getAnimeEpisodeUpdate` when the extension
   implements the newer combined API, otherwise `getAnimeDetails` / `getEpisodeList`.
   For videos the bridge follows Aniyomi's playback flow: the hoster API
   (ext-lib 16+) when the extension implements it, otherwise `getVideoList`;
   then `resolveVideo` or the legacy `getVideoUrl` for videos without a URL, then the
   source's own sort. The source's `headers` are merged into each video's headers
   (the video's own win), so Ink can hand URL + headers straight to mpv.

Errors come back as `{"error", "kind"}` with `kind` one of `network`, `cloudflare`,
`parse`, `notfound`, `internal`. A Cloudflare challenge (403/503 from Cloudflare with a
challenge page) is reported as `cloudflare` instead of being solved, since the bridge
has no WebView.

API additions beyond the spec, all optional for Ink: `Extension` also has
`libVersion` and, if it failed to load, `error`; each source has `configurable`;
`SAnime`/`SEpisode` carry the remaining source-api fields (`memo`, `fetch_type`,
`fillermark`, …) so they round-trip; `Video` may have `resolution`, `bitrate`,
`preferred`, `hoster`, `timestamps`. Filters serialize as
`{"type", "name", "state", "values"?}` with `type` one of `Header`, `Separator`,
`Select`, `Text`, `CheckBox`, `TriState`, `Group` (state is a list of filters), `Sort`
(state `{index, ascending}` or null); search applies them back by position.
Preferences serialize as `{"key", "type", "title", "summary", "enabled", "visible",
"value", "default", "entries"?, "entryValues"?}` with `type` one of `list`,
`multiSelect`, `switch`, `checkbox`, `editText`; `POST …/preferences` runs the
extension's change listener before saving, like the Android settings screen.

## Not supported (yet)

- Extensions that need a real **WebView** (`android.webkit.WebView`) or other Android APIs
  outside the compat layer fail to load or fail at call time with a message naming
  the missing class.
- **Torrent** extensions (`eu.kanade.tachiyomi.torrentutils`, needs TorrServer).
- Entries the source lists by **seasons** (`fetch_type = Seasons`); the episodes call
  reports that clearly instead of returning nothing.
- Thumbnail tiles (`getImageTile`) and local HTTP-server videos (`http://localhost:1`)
  are not wired up.
- `POST /cookies` from the spec's "future" note is not implemented; the cookie jar
  (`AndroidCookieJar.add`) is ready for it.

## Licenses

ink-bridge reuses code and libraries under these licenses, all compatible with
shipping it inside a closed or open application, as long as the notices travel with it.
(Ink itself has no license file yet; pick one before distributing.)

| Component | Use | License |
|---|---|---|
| [Aniyomi](https://github.com/aniyomiorg/aniyomi) `source-api`, `core/common` network classes | **Copied and modified** into `src/main/kotlin/eu/kanade/tachiyomi/**` and `mihon/…`; each file has a header saying so and what changed | Apache-2.0 ([text](licenses/Apache-2.0.txt)) |
| [aniyomiorg/extensions-lib](https://github.com/aniyomiorg/extensions-lib) | API reference only (signatures the Android stubs must match); no code copied | Apache-2.0 |
| [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server) | Technique only (APK → dex2jar → class loader); no code copied | MPL-2.0 |
| [dex2jar](https://github.com/ThexXTURBOXx/dex2jar) (`de.femtopedia.dex2jar`), with ASM | Library | Apache-2.0 (ASM: BSD-3-Clause) |
| [apk-parser](https://github.com/hsiafan/apk-parser) | Library | BSD-2-Clause |
| [Injekt](https://github.com/kohesive/injekt) | Library | MIT |
| OkHttp, Okio, RxJava 1, Kotlin stdlib, kotlinx.coroutines, kotlinx.serialization | Library | Apache-2.0 |
| [jsoup](https://jsoup.org) | Library | MIT |
| [NanoHTTPD](https://github.com/NanoHttpd/nanohttpd) | Library | BSD-3-Clause |
| [JSON-java](https://github.com/stleary/JSON-java) (org.json) | Library | Public Domain |
| [Rhino](https://github.com/mozilla/rhino) | Library, unmodified (backs the QuickJs shim) | MPL-2.0: file-level copyleft; shipping the unmodified jar only requires pointing to its source |
| Gradle wrapper | Build | Apache-2.0 |

Everything under `src/main/java/android*`, `src/main/java/app/ink`,
`src/main/kotlin/app/**` and the files in `eu/kanade/tachiyomi` without an Aniyomi
header was written for ink-bridge.

Extensions are downloaded by the user from repositories they add; ink-bridge does
not ship or redistribute any.

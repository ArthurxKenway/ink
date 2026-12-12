# ink-bridge: running Aniyomi extensions on Windows

Aniyomi extensions are Android APKs: Kotlin compiled to Dalvik bytecode, built
against `extensions-lib` and using OkHttp, Jsoup and a handful of Android APIs
(`SharedPreferences`, `Application`, `Uri`, `Base64`, `Log`). They cannot run in
Dart. Ink runs them in a small JVM sidecar, **ink-bridge**, using the same
technique Suwayomi-Server uses for Mihon manga extensions:

1. Download the APK from the user's repository.
2. Read `AndroidManifest.xml` metadata (`tachiyomi.animeextension.class`,
   `tachiyomi.animeextension.factory`, `tachiyomi.animeextension.nsfw`).
3. Convert `classes.dex` to a JAR with **dex2jar**.
4. Load it with a child-first `URLClassLoader` on a classpath containing
   Aniyomi's `source-api` / `extensions-lib` classes and an **Android
   compatibility layer** (stubs for `android.*`, a file-backed
   `SharedPreferences`, `Application` context, `android.util.Base64`, etc.).
5. Instantiate the `AnimeSource` / `AnimeSourceFactory` and serve it over HTTP.

Ink starts the bridge itself (Settings → Anime extensions). It looks for:

- Java: `<app dir>\jre\bin\java.exe`, then `%JAVA_HOME%`, then `java` on PATH.
  Java 17+ is required.
- The bridge: `<app dir>\bridge\ink-bridge.jar`, or a path set in Settings.

## Process contract

```
java -jar ink-bridge.jar --port 0 --data <dir>
```

- `--port 0` means pick a free port. Bind to `127.0.0.1` only.
- `--data` is where installed extensions, converted JARs and preferences live.
- When ready, print exactly one line to stdout: `INK_BRIDGE_LISTENING http://127.0.0.1:<port>`
- Every request must carry the header `X-Ink-Token`, whose value is the
  `INK_BRIDGE_TOKEN` environment variable Ink sets when launching. Reject others
  with 401. (Stops other local software from driving the bridge.)

## HTTP API (JSON, UTF-8)

Errors: non-2xx with `{"error": "message", "kind": "network|cloudflare|parse|notfound|internal"}`.

| Method & path | Body / query | Returns |
|---|---|---|
| `GET /health` | | `{"version": "0.1.0", "extensionsLib": "16"}` |
| `GET /extensions` | | `[Extension]` installed |
| `POST /extensions/install` | `{"pkg", "apkUrl", "iconUrl"}` | `Extension` |
| `DELETE /extensions/{pkg}` | | `{}` |
| `GET /sources/{id}/filters` | | `[Filter]` (Aniyomi `AnimeFilterList`, serialized) |
| `GET /sources/{id}/popular?page=1` | | `AnimesPage` |
| `GET /sources/{id}/latest?page=1` | | `AnimesPage` |
| `POST /sources/{id}/search` | `{"query", "page", "filters": [Filter]?}` | `AnimesPage` |
| `POST /sources/{id}/details` | `SAnime` | `SAnime` |
| `POST /sources/{id}/episodes` | `SAnime` | `[SEpisode]` (source order, newest first) |
| `POST /sources/{id}/videos` | `SEpisode` | `[Video]` |
| `GET /sources/{id}/preferences` | | `[Preference]` |
| `POST /sources/{id}/preferences` | `{"key", "value"}` | `{}` |

Types mirror Aniyomi's `source-api` (field names unchanged so serialization is trivial):

```jsonc
// Extension
{ "pkg": "eu.kanade.tachiyomi.animeextension.en.example", "name": "Example",
  "versionName": "14.5", "versionCode": 5, "lang": "en", "nsfw": false,
  "sources": [ { "id": "1234567890", "name": "Example", "lang": "en",
                 "baseUrl": "https://example.org", "supportsLatest": true } ] }

// AnimesPage
{ "animes": [SAnime], "hasNextPage": true }

// SAnime  (status: 0 unknown, 1 ongoing, 2 completed, 3 licensed,
//                  4 publishing finished, 5 cancelled, 6 on hiatus)
{ "url": "/anime/123", "title": "", "artist": null, "author": null,
  "description": null, "genre": "Action, Drama", "status": 1,
  "thumbnail_url": "https://…", "initialized": false }

// SEpisode
{ "url": "/ep/1", "name": "Episode 1", "date_upload": 1700000000000,
  "episode_number": 1.0, "scanlator": null }

// Video
{ "url": "…", "quality": "1080p", "videoUrl": "https://…m3u8",
  "headers": { "Referer": "…" },
  "subtitleTracks": [ { "url": "…vtt", "lang": "English" } ],
  "audioTracks": [ { "url": "…", "lang": "Japanese" } ] }
```

Notes for the implementation:

- `getVideoList` results often need `videoUrl` resolved (`getVideoUrl`) and the
  source's `headers` merged into each `Video.headers`. Do that in the bridge so
  Ink can hand URL + headers straight to mpv.
- Sources are called with the extension's own OkHttp client; keep one
  `NetworkHelper` with a persistent cookie jar per data dir.
- Cloudflare: return `kind: "cloudflare"` so Ink can offer its WebView flow, and
  accept cookies back via a future `POST /cookies` endpoint.

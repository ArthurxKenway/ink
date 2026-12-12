# Ink

Light novels and anime on the Windows desktop, using the same extensions as
**LNReader** (novels) and **Aniyomi** (anime).

| Content | Extension format | How Ink runs it | Status |
|---|---|---|---|
| Novels | LNReader JS plugins (`plugins.min.json` repos) | Embedded QuickJS via `flutter_js`, with Ink's runtime supplying LNReader's module set (cheerio, htmlparser2, dayjs, `@libs/*`) | Working |
| Anime | Aniyomi APKs (`index.min.json` repos) | `ink-bridge`, a JVM sidecar (dex2jar + Android shims), over a local HTTP API | Dart client and protocol done; bridge not built yet. See [docs/ANIYOMI_BRIDGE.md](docs/ANIYOMI_BRIDGE.md) |

## Setting up a Windows build

1. **Visual Studio 2022** with the *Desktop development with C++* workload
   (`flutter doctor` must show a ✓ for Visual Studio).
2. **Developer Mode** on (Settings → Privacy & security → For developers);
   Flutter plugins need symlinks.
3. **No spaces in the path.** Flutter's native-asset build hooks fail when the
   SDK or project path contains spaces (this folder is under `E:\old lap data\…`).
   Either move the SDK and project, or map a drive letter for the session:
   ```powershell
   subst W: "E:\old lap data\old laptop files"
   cd W:\dev\Anime\ink
   W:\flutter_sdk\flutter\bin\flutter.bat run -d windows
   ```

## Layout

```
lib/
  core/        models, persistence (library, settings), extension manager
  ln/          LNReader plugin host (Dart side) and plugin installer
  anime/       ink-bridge client and Aniyomi repo parsing
  platform/    desktop (dart:io, QuickJS) vs. web-preview implementations
  reader/      chapter HTML → typographic blocks
  screens/     library, browse, source, title, reader, player, history, settings
  theme/ ui/   design tokens and shared components
tools/lnruntime/   JS runtime bundled into assets/js/ln_runtime.js
tools/devproxy.mjs dev-only relay for the browser preview
```

## The LNReader runtime

`tools/lnruntime` bundles the JS side. After changing it:

```powershell
cd tools/lnruntime; npm install; npm test
```

`npm test` rebuilds the bundle (and copies it into `assets/js/`), then loads
live plugins from the official repo into a real QuickJS (WASM build) and runs
popular → search → details → chapter. Pass plugin ids to test others:
`node test/harness.mjs wuxiaworld lnmtl`. Plugins that fail with HTTP 403 are
behind Cloudflare; see *Known gaps*.

## Browser preview (UI work without a Windows toolchain)

```powershell
flutter build web --dart-define=INK_DEV_PROXY=http://localhost:8787 --no-web-resources-cdn
node tools/devproxy.mjs build/web     # open http://localhost:8787
```

Novels work end to end in the preview. Storage is in-memory, and anime needs
the desktop build.

## Known gaps

- **Cloudflare-protected sources** (NovelUpdates, Royal Road, ScribbleHub…)
  need a WebView step to obtain clearance cookies, as LNReader's "open in
  WebView" does. Planned: WebView2 window that feeds cookies to Ink's HTTP client.
- **ink-bridge** itself (Kotlin/JVM) still has to be written against the spec.
- Legacy text encodings (GBK, Shift-JIS) are decoded as UTF-8.
- `fetchProto` (used by a few plugins) is not supported.

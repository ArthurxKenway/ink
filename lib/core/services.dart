import 'dart:async';

import '../addons/local_stream_engine.dart';
import '../addons/engine/engine_process_io.dart' if (dart.library.js_interop) '../addons/engine/engine_process_web.dart' show defaultDownloadDir;
import '../addons/stremio_addon_service.dart';
import '../browser/ad_block.dart';
import '../browser/unblock_proxy.dart';
import '../browser/web_engine.dart' show ensureWebEnvironment;
import '../downloads/local_download_engine.dart';
import '../feeds/feed_source_service.dart';
import '../games/games.dart';
import '../ln/ln_plugins.dart';
import '../ln/ln_runtime.dart';
import '../music/music_service.dart';
import '../music/yt_dlp.dart';
import '../music/presence/discord_presence.dart';
import '../music/yt_streams.dart';
import '../music/ytmusic.dart';
import '../music/yt_dlp_host.dart';
import '../platform/android_native.dart';
import '../platform/platform.dart';
import 'backup.dart';
import 'extensions.dart';
import 'app_update_host.dart';
import 'app_updater.dart';
import 'first_run_setup_service.dart';
import 'models.dart';
import 'store.dart';
import 'updates.dart';

/// App-wide services, initialised once in main(). (Not named Ink: that clashes with Flutter's Ink widget.)
class App {
  static late final InkHttpClient http;
  static late final Store store;
  static late final Settings settings;
  static late final Library library;
  static late final LnRuntime lnRuntime;
  static late final Extensions extensions;
  static late final LibraryUpdater updater;
  static late final Backups backups;
  static late final Games games;
  static late final StremioAddonService addons;
  static late final LocalStreamEngine engine;
  static late final LocalDownloadEngine downloads;
  static late final FeedSourceService feeds;
  static late final FirstRunSetup firstRun;
  static late final AppUpdater appUpdater;
  static late final MusicService music;

  /// The folder downloads go to.
  static String get downloadDir => settings.downloadDir ?? defaultDownloadDir();

  /// Private DNS or Split connection start is on (Settings → Network).
  static bool get unblocking => settings.splitTls || settings.dns != 'system';

  /// Makes the Network settings take effect everywhere. Runs whenever a setting changes.
  static Future<void> applyNetwork() async {
    setDnsOverHttps(settings.dns);
    final port = settings.splitTls ? await UnblockProxy.direct.start() : null;
    setSplitProxy(settings.splitTls ? port : null);
    // Extensions open web pages of their own on Android, before you ever open the Web tab.
    if (onAndroid && unblocking) unawaited(ensureWebEnvironment().catchError((Object _) {}));
  }

  /// The proxy the player should open [url] through: empty for none.
  static Future<String> mediaProxy(String url) async {
    final u = Uri.tryParse(url);
    if (!unblocking || u == null || !u.isScheme('https')) return '';
    await UnblockProxy.direct.start();
    return UnblockProxy.direct.url ?? '';
  }

  static Future<void> init() async {
    http = createHttp();
    store = Store(await openKv());
    settings = Settings(store);
    library = Library(store);
    games = Games(store, http);
    addons = StremioAddonService(http, store);
    feeds = FeedSourceService(http, store);
    await Future.wait([settings.load(), library.load(), games.load(), addons.load(), feeds.load()]);
    await applyNetwork();
    settings.addListener(() => unawaited(applyNetwork()));
    // Before anything saves: a new install has no settings file and no titles yet.
    final freshInstall = await store.readJson('settings') == null && library.all().isEmpty;
    lnRuntime = LnRuntime(http, store);
    // Nothing runs until you open Music: yt-dlp and the player start on first use.
    music = MusicService(
      store,
      YtDlp(YtDlpHostImpl(), proxy: () => mediaProxy('https://www.youtube.com')),
      ytm: YtMusic.http(http),
      streams: YtStreams.http(http),
      io: MusicIo(fetch: (u) async {
        final r = await http.get('$u');
        return r.status == 200 ? r.decode() : null;
      }),
    );
    if (discordAvailable) {
      final discord = DiscordPresence(music, enabled: () => settings.discordMusic)..start();
      settings.addListener(discord.changed);
    }
    extensions = Extensions(http, store, settings, LnPlugins(http, store, lnRuntime), createBridgeLauncher());
    updater = LibraryUpdater(library, extensions);
    backups = Backups(store, library, settings, games, addons, feeds)..start();
    await extensions.init();
    // The bundled starter setup, the first time Ink opens.
    firstRun = FirstRunSetup(
      store: store,
      settings: settings,
      backups: backups,
      addons: addons,
      syncRepositories: () => Future.wait([extensions.refreshAvailable(MediaKind.novel), extensions.refreshAvailable(MediaKind.anime), extensions.refreshAvailable(MediaKind.manga)]),
      // The engines extensions run in: the LNReader plugin engine and ink-bridge.
      startEngines: () => Future.wait([
        lnRuntime.ensureReady(),
        if (extensions.bridgeState != BridgeState.running) extensions.startBridge(quiet: true),
      ]),
    );
    await firstRun.runIfNeeded(freshInstall: freshInstall);
    appUpdater = AppUpdater(host: AppUpdateHost(), settings: settings)..start();
    unawaited(AdBlocker.instance.load());
    engine = LocalStreamEngine(http);
    // In the background: launch shouldn't wait for it.
    unawaited(engine.start(enabled: settings.streamEngine));
    downloads = LocalDownloadEngine(http, rules: () => settings.siteRules, proxy: () async => unblocking ? await UnblockProxy.instance.start().then((_) => UnblockProxy.instance.url) : null);
    unawaited(downloads.start(dir: downloadDir));
  }
}

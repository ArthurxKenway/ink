import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../../core/models.dart' show InkException;
import '../../platform/android_native.dart';
import '../game.dart';
import 'pc_files.dart';
import 'pc_tuning.dart';

/// How the last PC game ended.
typedef PcEnd = ({String id, int seconds, bool shown, bool ended, bool byYou});

/// Windows games on Android. The engine is Winlator's; its large files are downloaded the
/// first time you set this up. The Android end is PcGames.kt and the pcgames module.
class PcEngine extends ChangeNotifier {
  static const _url = 'https://github.com/brunodev85/winlator/releases/download/v11.3.0/Winlator_11.3.apk';
  static const _sha256 = '5593adf02d807874fed7a734bdc90b9bbbdd85aae1f4403c38369f17799630dc';
  static const downloadSize = 157728899;

  /// The download and the unpacked engine side by side, with some room to work.
  static const roomNeeded = 1200 << 20;

  bool loaded = false;

  /// Why this device can't do it, if it can't.
  String? unsupported;
  bool installed = false;

  /// May read the games in your folders.
  bool files = false;
  String folder = '', games = '';
  Map<String, String> storage = const {};
  PcDevice device = const PcDevice();

  /// Setting up: what it's doing, and how far along (null when that isn't known).
  String? busy;
  double? progress;
  Object? error;
  bool _cancel = false;

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await AndroidNative.call<T>(method, args);
    } on PlatformException catch (e) {
      throw InkException(e.message ?? 'That didn’t work.');
    }
  }

  Future<void> refresh() async {
    final s = (await _call<Map<Object?, Object?>>('pcStatus')) ?? const {};
    unsupported = s['unsupported'] as String?;
    installed = s['installed'] == true;
    files = s['files'] == true;
    folder = s['folder'] as String? ?? '';
    games = s['games'] as String? ?? '';
    storage = (s['storage'] as Map? ?? const {}).cast<String, String>();
    device = PcDevice.fromJson(jsonDecode(s['device'] as String? ?? '{}') as Map<String, dynamic>);
    loaded = true;
    notifyListeners();
  }

  bool get enoughRoom => device.free == 0 || device.free > roomNeeded;

  void _step(String what, [double? at]) {
    // Told about every few kilobytes; redraw for every half percent.
    final same = busy == what && progress != null && at != null && (at - progress!).abs() < .005 && at < 1;
    if (same) return;
    busy = what;
    progress = at;
    notifyListeners();
  }

  /// Downloads and unpacks the engine. Picks up a download that was stopped.
  Future<void> setUp() async {
    if (busy != null) return;
    _cancel = false;
    error = null;
    _step('Downloading');
    // Android may pause an app you leave; the notification keeps this going.
    void notify(int percent) => unawaited(AndroidNative.call<void>('downloads', {'active': percent < 0 ? 0 : 1, 'text': 'Setting up PC games', 'percent': percent}).catchError((Object _) {}));
    var told = -1;
    StreamSubscription<double>? unpacking;
    try {
      await AndroidNative.allow('notifications').catchError((Object _) => false);
      final apk = '$folder/engine.apk';
      if (!fileExists(apk)) {
        await downloadFile(_url, apk, size: downloadSize, cancelled: () => _cancel, onProgress: (n) {
          _step('Downloading', n / downloadSize);
          final percent = n * 100 ~/ downloadSize;
          if (percent != told) notify(told = percent);
        });
      }
      _step('Checking the download');
      unpacking = AndroidNative.pcProgress.listen((v) => _step(v >= 1 ? 'Setting up Windows' : 'Unpacking', v >= 1 ? null : v));
      await _call<void>('pcInstall', {'file': apk, 'sha256': _sha256});
      await refresh();
    } catch (e) {
      if (!_cancel) error = e;
    } finally {
      await unpacking?.cancel();
      notify(-1);
      busy = null;
      progress = null;
      notifyListeners();
    }
  }

  /// Only the download can be stopped; unpacking takes under a minute or two.
  bool get canCancel => busy == 'Downloading';
  void cancel() => _cancel = true;

  /// Deletes the engine and every Windows folder, saves included.
  Future<void> remove() async {
    busy = 'Removing';
    notifyListeners();
    try {
      await _call<void>('pcRemove');
    } finally {
      busy = null;
      await refresh();
    }
  }

  Future<bool> allowFiles() async {
    files = await AndroidNative.allow('allFiles');
    notifyListeners();
    return files;
  }

  /// Every program in the Windows folders, for noticing what an installer added.
  Future<List<PcFile>> windowsPrograms() async => [
        for (final d in await _call<List<Object?>>('pcDrives') ?? const []) ...await findPrograms('$d'),
      ];

  Future<void> start({required String id, required String name, required String exe, String? args, int? accent, required PcSettings settings}) async {
    if (!loaded) await refresh();
    if (unsupported != null) throw InkException(unsupported!);
    if (!installed) throw InkException('Set up PC games first: Games, then PC games.');
    final inside = exe.startsWith('$games/') || exe.contains('/files/rootfs/');
    if (!inside && !files && !await allowFiles()) throw InkException('Android has to allow Ink to read your files, or the game can’t open its own.');
    unawaited(AndroidNative.allow('notifications').catchError((Object _) => false));
    await _call<void>(
      'pcPlay',
      jsonEncode({
        ...tune(device, settings).launch(settings),
        'id': id,
        'name': name,
        'exe': exe,
        'args': args ?? '',
        'accent': accent ?? 0xFFFF5A36,
      }),
    );
  }

  Future<void> play(Game g) => start(id: g.id, name: g.title, exe: g.exe ?? '', args: g.args, accent: g.accent, settings: g.pcSettings);

  /// Which game is open, and how the last one ended if none is.
  Future<({String? running, PcEnd? last})> check() async {
    final r = await _call<Map<Object?, Object?>>('pcLast') ?? const {};
    PcEnd? last;
    try {
      final j = jsonDecode(r['last'] as String? ?? 'null');
      if (j is Map) last = (id: '${j['id']}', seconds: (j['seconds'] as num?)?.toInt() ?? 0, shown: j['shown'] == true, ended: j['ended'] == true, byYou: j['byYou'] == true);
    } on FormatException {
      // Cut off while it was being written.
    }
    return (running: r['running'] as String?, last: last);
  }

  Future<void> stop() => _call<void>('pcStop');

  /// Whether the game's files are in Ink's own storage.
  bool holds(Game g) => games.isNotEmpty && g.exe?.startsWith('$games/') == true;

  /// The folder in Ink's storage a copied game is in.
  String? copyOf(Game g) => holds(g) ? '$games/${g.exe!.substring(games.length + 1).split('/').first}' : null;

  Future<void> forget(Game g, {required bool files}) async {
    if (g.pcSettings.own) await _call<void>('pcForget', g.id);
    final copy = copyOf(g);
    if (files && copy != null) await deleteFolder(copy);
  }
}

/// A game failed when it went away on its own before it showed anything, or right after.
bool pcFailed(PcEnd e) => !e.byYou && (e.ended ? (!e.shown || e.seconds < 20) : e.seconds == 0);

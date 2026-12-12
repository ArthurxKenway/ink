import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../platform/contracts.dart';
import 'engine/engine_process_io.dart' if (dart.library.js_interop) 'engine/engine_process_web.dart';
import 'stremio_addon_service.dart';

enum EngineState {
  /// Not bundled with this copy of Ink (or the web build).
  missing,

  /// Bundled, but turned off in Settings.
  off,
  starting,
  running,
  failed,
}

/// The built-in torrent streaming engine: a TorrServer binary bundled beside Ink,
/// started in the background on 127.0.0.1. It turns a torrent (`infoHash` + `fileIdx`)
/// into a local HTTP address the player opens like any direct link.
class LocalStreamEngine extends ChangeNotifier {
  LocalStreamEngine(this._http);
  final InkHttpClient _http;

  static const host = '127.0.0.1';
  static const port = 8090;
  static const base = 'http://$host:$port';

  EngineState state = EngineState.missing;
  String? error;
  String? version;
  String? path;

  /// Another TorrServer was already running on the port; Ink uses it and leaves it alone.
  bool external = false;
  EngineProcess? _proc;
  Future<void>? _starting;

  bool get running => state == EngineState.running;
  List<String> get logs => _proc?.logs ?? const [];

  void _set(EngineState s, {String? err}) {
    state = s;
    error = err;
    AddonStream.torrentPlayable = s == EngineState.running;
    notifyListeners();
  }

  /// Answers when the engine is up: GET /echo returns its version.
  Future<String?> echo() async {
    try {
      final r = await _http.get('$base/echo').timeout(const Duration(seconds: 2));
      return r.ok ? r.decode().trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// Finds and starts the engine. Safe to call more than once.
  Future<void> start({bool enabled = true}) => _starting ??= _start(enabled).whenComplete(() => _starting = null);

  Future<void> _start(bool enabled) async {
    if (running) return;
    if (!engineSupported) return _set(EngineState.missing);
    path = await findEngine();
    // Someone's own TorrServer on the same port works just as well.
    final already = await echo();
    if (already != null) {
      version = already;
      external = true;
      return _set(EngineState.running);
    }
    if (path == null) return _set(EngineState.missing);
    if (!enabled) return _set(EngineState.off);
    _set(EngineState.starting);
    try {
      final proc = await spawnEngine(path!, port);
      _proc = proc;
      external = false;
      var exited = false;
      unawaited(proc.exitCode.then((code) {
        exited = true;
        if (_proc != proc) return;
        _proc = null;
        if (state != EngineState.off) _set(EngineState.failed, err: 'The engine stopped (exit code $code).');
      }));
      final until = DateTime.now().add(const Duration(seconds: 25));
      while (DateTime.now().isBefore(until) && !exited) {
        final v = await echo();
        if (v != null) {
          version = v;
          await configure();
          return _set(EngineState.running);
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      if (!exited) {
        proc.kill();
        _proc = null;
      }
      _set(EngineState.failed, err: exited ? 'The engine stopped while starting.' : 'The engine didn’t answer within 25 seconds.');
    } catch (e) {
      _set(EngineState.failed, err: '$e');
    }
  }

  // ------------------------------------------------------------- tuning

  /// 64 MB cache in memory, nothing written to disk, and only ~10 MB (15%) read before
  /// playback starts. TorrServer ships with 50% (32 MB), which on a slow torrent takes
  /// longer than its own 30-second stream timeout, so the player waits forever.
  static const tuning = {
    'CacheSize': 64 * 1024 * 1024,
    'ReaderReadAHead': 95,
    'PreloadCache': 15,
    'UseDisk': false,
    // Don't advertise the engine to other devices on the network.
    'EnableBonjour': false,
    'EnableDLNA': false,
  };

  static int get preloadTarget => (tuning['CacheSize'] as int) * (tuning['PreloadCache'] as int) ~/ 100;

  Future<InkResponse> _post(String path, Object body) => _http
      .send(InkRequest('$base$path', method: 'POST', headers: {'Content-Type': 'application/json'}, body: Uint8List.fromList(utf8.encode(jsonEncode(body)))))
      .timeout(const Duration(seconds: 10));

  /// Applies [tuning]. `set` replaces every setting, so the current ones are read
  /// first and only these fields change.
  Future<void> configure() async {
    try {
      final r = await _post('/settings', {'action': 'get'});
      final current = r.ok ? r.json() : null;
      if (current is! Map) return;
      await _post('/settings', {
        'action': 'set',
        'sets': {...Map<String, dynamic>.from(current), ...tuning},
      });
    } catch (_) {}
  }

  // ------------------------------------------------------------- torrents

  /// What the engine knows about a torrent right now, or null if it doesn't have it.
  Future<TorrentStatus?> status(String hash) async {
    try {
      final r = await _post('/torrents', {'action': 'get', 'hash': hash.toLowerCase()});
      final j = r.ok ? r.json() : null;
      return j is Map ? TorrentStatus.fromJson(Map<String, dynamic>.from(j)) : null;
    } catch (_) {
      return null;
    }
  }

  /// Bytes that must be in memory before the player opens the stream (1–2 MB).
  static const readyBytes = 2 * 1024 * 1024;

  /// Gets a torrent ready to play and returns the address to open:
  /// 1. add it (memory only, not kept);
  /// 2. wait for its file list, then pick the file (the addon's, else the largest video);
  /// 3. start the engine's preload and wait until [readyBytes] are in memory.
  /// [onStatus] gets the engine's numbers as they change. Throws when no one shares the
  /// torrent or it stops downloading.
  Future<String> prepare(String url, {String? title, void Function(TorrentStatus st)? onStatus, Duration poll = const Duration(milliseconds: 500)}) async {
    final t = parseStreamUrl(url);
    if (t == null) return url;
    try {
      await _post('/torrents', {'action': 'add', 'link': t.link, 'title': ?title, 'save_to_db': false});
    } catch (_) {}

    // Metadata: the file list arrives from peers.
    TorrentStatus? st;
    final metaUntil = DateTime.now().add(const Duration(seconds: 60));
    while (true) {
      st = await status(t.hash);
      if (st != null) onStatus?.call(st);
      if (st != null && st.hasFiles) break;
      if (DateTime.now().isAfter(metaUntil)) {
        throw InkException('No one is sharing this torrent right now.', hint: 'The engine found no peers with it within a minute. Try another stream.');
      }
      await Future<void>.delayed(poll);
    }

    final index = t.index ?? st.mainVideo;
    final ready = streamUrlFor(t.link, index);

    // The engine's preload: a GET on the stream with `preload` (this TorrServer has no
    // preload action). It answers when done; progress shows in `preloaded_bytes`.
    unawaited(_http.get('$base/stream?link=${Uri.encodeComponent(t.link)}${index == null ? '' : '&index=$index'}&preload').timeout(const Duration(minutes: 5)).then((_) {}, onError: (_) {}));

    var best = st.preloaded;
    var lastGrowth = DateTime.now();
    while (true) {
      st = await status(t.hash);
      if (st != null) {
        onStatus?.call(st);
        if (st.preloaded >= readyBytes || st.preloadDone) return ready;
        if (st.preloaded > best) {
          best = st.preloaded;
          lastGrowth = DateTime.now();
        }
      }
      if (DateTime.now().difference(lastGrowth) > const Duration(seconds: 45)) {
        final peers = st?.activePeers ?? 0;
        throw InkException(
          'This torrent is barely downloading.',
          hint: 'Only ${_size(best)} arrived from $peers peer${peers == 1 ? '' : 's'} in the last 45 seconds. Try another stream; smaller files with more seeders start faster.',
        );
      }
      await Future<void>.delayed(poll);
    }
  }

  static String _size(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).round()} KB';

  /// Lets go of a torrent: its peers disconnect and its memory is freed.
  Future<void> drop(String hash) async {
    try {
      await _post('/torrents', {'action': 'rem', 'hash': hash.toLowerCase()});
    } catch (_) {}
  }

  /// The torrent hash, magnet link and file number inside an engine stream address.
  static ({String hash, String link, int? index})? parseStreamUrl(String url) {
    if (!url.startsWith('$base/stream')) return null;
    final q = Uri.parse(url).queryParameters;
    final link = q['link'];
    if (link == null) return null;
    final m = RegExp(r'btih:([0-9a-zA-Z]+)').firstMatch(link);
    return (hash: (m?.group(1) ?? link).toLowerCase(), link: link, index: int.tryParse(q['index'] ?? ''));
  }

  static String streamUrlFor(String link, int? index) => '$base/stream?link=${Uri.encodeComponent(link)}${index == null ? '' : '&index=$index'}&play';

  /// Stops the engine Ink started (never someone else's).
  Future<void> stop({bool turnedOff = false}) async {
    final proc = _proc;
    _proc = null;
    proc?.kill();
    if (turnedOff) {
      _set(path == null ? EngineState.missing : EngineState.off);
    } else if (!external) {
      AddonStream.torrentPlayable = false;
    }
  }

  /// Well-known open trackers, added to every magnet link so peers turn up quickly
  /// even when the addon names none (TorrServer adds its own list on top).
  static const fallbackTrackers = [
    'udp://tracker.opentrackr.org:1337/announce',
    'udp://open.stealth.si:80/announce',
    'udp://tracker.torrent.eu.org:451/announce',
    'udp://explodie.org:6969/announce',
    'udp://exodus.desync.com:6969/announce',
  ];

  /// The local address that plays [s]. TorrServer numbers files from 1;
  /// addons give `fileIdx` from 0. Trackers ride along in a magnet link.
  static String streamUrl(AddonStream s) {
    final hash = s.infoHash!.toLowerCase();
    final trackers = {...s.trackers, ...fallbackTrackers};
    final link = 'magnet:?xt=urn:btih:$hash${[for (final t in trackers) '&tr=${Uri.encodeComponent(t)}'].join()}';
    // Without a fileIdx the file is chosen once the torrent's file list is known.
    return streamUrlFor(link, s.fileIdx == null ? null : s.fileIdx! + 1);
  }
}

/// A torrent's progress in the engine.
class TorrentStatus {
  TorrentStatus({required this.stat, this.activePeers = 0, this.totalPeers = 0, this.seeders = 0, this.speed = 0, this.preloaded = 0, this.preloadSize, this.files = const []});
  final String stat;
  final int activePeers, totalPeers, seeders;

  /// Bytes per second.
  final double speed;
  final int preloaded;
  final int? preloadSize;

  /// The torrent's files: TorrServer's 1-based id, path, size.
  final List<({int id, String path, int length})> files;

  bool get hasFiles => files.isNotEmpty;

  /// The engine finished its own preload.
  bool get preloadDone => (preloadSize ?? 0) > 0 && preloaded >= preloadSize!;

  /// Progress towards playback starting, 0–1: until [LocalStreamEngine.readyBytes]
  /// (or the engine's whole preload, if smaller) are in memory.
  double get preload {
    final size = preloadSize ?? 0;
    final target = size > 0 && size < LocalStreamEngine.readyBytes ? size : LocalStreamEngine.readyBytes;
    return (preloaded / target).clamp(0, 1).toDouble();
  }

  static const videoExtensions = ['.mkv', '.mp4', '.avi', '.webm', '.m4v', '.mov', '.ts', '.wmv'];

  /// The id of the largest video file, or of the largest file when none looks like video.
  int? get mainVideo {
    if (files.isEmpty) return null;
    final videos = files.where((f) => videoExtensions.any(f.path.toLowerCase().endsWith)).toList();
    final pool = videos.isEmpty ? files : videos;
    return pool.reduce((a, b) => b.length > a.length ? b : a).id;
  }

  factory TorrentStatus.fromJson(Map<String, dynamic> j) {
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    final files = j['file_stats'];
    return TorrentStatus(
      stat: j['stat_string'] as String? ?? '',
      activePeers: n('active_peers'),
      totalPeers: n('total_peers'),
      seeders: n('connected_seeders'),
      speed: (j['download_speed'] as num?)?.toDouble() ?? 0,
      preloaded: n('preloaded_bytes'),
      preloadSize: (j['preload_size'] as num?)?.toInt(),
      files: [
        for (final f in (files is List ? files : const []))
          if (f is Map && f['id'] is num) (id: (f['id'] as num).toInt(), path: '${f['path'] ?? ''}', length: (f['length'] as num?)?.toInt() ?? 0),
      ],
    );
  }
}

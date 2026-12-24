import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../addons/engine/engine_process_io.dart' if (dart.library.js_interop) '../addons/engine/engine_process_web.dart';
import '../core/models.dart';
import '../platform/android_native.dart';
import '../platform/contracts.dart';
import 'site_rules.dart';

enum DownloadEngineState { missing, starting, running, failed }

enum DownloadStatus { active, waiting, paused, complete, error, removed }

/// One download as aria2 reports it.
class DownloadItem {
  DownloadItem({
    required this.gid,
    required this.status,
    required this.name,
    this.total = 0,
    this.done = 0,
    this.speed = 0,
    this.dir,
    this.files = const [],
    this.error,
    this.torrent = false,
    this.followedBy,
  });

  final String gid;
  final DownloadStatus status;
  final String name;
  final int total, done;

  /// Bytes per second.
  final int speed;
  final String? dir;

  /// Paths of the files on disk.
  final List<String> files;
  final String? error;
  final bool torrent;

  /// A magnet link's metadata step points to the real download that follows it.
  final List<String>? followedBy;

  double? get progress => total > 0 ? done / total : null;

  Duration? get eta => speed > 0 && total > done ? Duration(seconds: ((total - done) / speed).ceil()) : null;

  bool get finished => status == DownloadStatus.complete;
  bool get running => status == DownloadStatus.active || status == DownloadStatus.waiting;

  /// The file to open or locate: the single file, else the folder.
  String? get mainPath {
    if (files.length == 1) return files.first;
    if (files.isEmpty) return dir;
    final first = files.first.replaceAll('\\', '/');
    final base = (dir ?? '').replaceAll('\\', '/');
    if (base.isNotEmpty && first.startsWith('$base/')) {
      final top = first.substring(base.length + 1).split('/').first;
      return '$base/$top';
    }
    return dir;
  }

  factory DownloadItem.fromJson(Map<String, dynamic> j) {
    int n(String k) => int.tryParse('${j[k] ?? 0}') ?? 0;
    final files = [
      for (final f in (j['files'] as List? ?? const []))
        if (f is Map && (f['path'] as String? ?? '').isNotEmpty) f['path'] as String,
    ];
    final bt = j['bittorrent'];
    final btName = bt is Map && bt['info'] is Map ? (bt['info'] as Map)['name'] as String? : null;
    String? uriName;
    for (final f in (j['files'] as List? ?? const [])) {
      final uris = f is Map ? f['uris'] as List? : null;
      if (uris != null && uris.isNotEmpty && uris.first is Map) {
        final u = Uri.tryParse('${(uris.first as Map)['uri']}');
        if (u != null && u.pathSegments.isNotEmpty) uriName = Uri.decodeComponent(u.pathSegments.last);
        break;
      }
    }
    final path = files.isNotEmpty ? files.first.replaceAll('\\', '/').split('/').last : null;
    final status = switch (j['status']) {
      'active' => DownloadStatus.active,
      'waiting' => DownloadStatus.waiting,
      'paused' => DownloadStatus.paused,
      'complete' => DownloadStatus.complete,
      'removed' => DownloadStatus.removed,
      _ => DownloadStatus.error,
    };
    final followed = j['followedBy'];
    return DownloadItem(
      gid: j['gid'] as String,
      status: status,
      name: btName ?? (files.length == 1 ? path : null) ?? uriName ?? path ?? (bt != null ? 'Getting torrent details…' : 'Download'),
      total: n('totalLength'),
      done: n('completedLength'),
      speed: n('downloadSpeed'),
      dir: j['dir'] as String?,
      files: files,
      error: status == DownloadStatus.error ? (j['errorMessage'] as String? ?? 'Failed (code ${j['errorCode']})') : null,
      torrent: bt != null || j['infoHash'] != null,
      followedBy: followed is List ? [for (final g in followed) '$g'] : null,
    );
  }
}

/// A bundled aria2c, run in the background on 127.0.0.1 and driven over JSON-RPC.
/// It downloads links, magnet links and .torrent files you give it into your
/// download folder, and stops seeding as soon as a torrent finishes.
class LocalDownloadEngine extends ChangeNotifier {
  LocalDownloadEngine(this._http, {String? secret, List<SiteRule> Function()? rules, Future<String?> Function()? proxy})
      : _secret = secret ?? _token(),
        rules = rules ?? (() => const []),
        proxy = proxy ?? (() async => null);

  /// A proxy for web downloads (Ink's unblocking proxy, when it's switched on).
  final Future<String?> Function() proxy;
  final InkHttpClient _http;

  /// The per-site header rules, read each time a download starts.
  final List<SiteRule> Function() rules;

  static const port = 6800;
  static const rpcUrl = 'http://127.0.0.1:$port/jsonrpc';

  /// Only Ink may control it: every call carries this.
  final String _secret;
  static String _token() {
    final r = Random.secure();
    return List.generate(24, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  DownloadEngineState state = DownloadEngineState.missing;
  String? error;
  String? version;
  String? path;
  EngineProcess? _proc;
  Future<void>? _starting;
  Timer? _poll;
  int _id = 0;

  List<DownloadItem> items = const [];
  final _updates = StreamController<List<DownloadItem>>.broadcast();

  /// Every download, refreshed about once a second while any is running.
  Stream<List<DownloadItem>> get updates => _updates.stream;

  bool get running => state == DownloadEngineState.running;
  List<String> get logs => _proc?.logs ?? const [];
  int get activeCount => items.where((i) => i.running || i.status == DownloadStatus.paused).length;

  void _set(DownloadEngineState s, {String? err}) {
    state = s;
    error = err;
    notifyListeners();
  }

  // ------------------------------------------------------------- process

  Future<void> start({required String dir}) => _starting ??= _start(dir).whenComplete(() => _starting = null);

  Future<void> _start(String dir) async {
    if (running) return;
    path = await findBundled('aria2c');
    if (path == null) return _set(DownloadEngineState.missing);
    _set(DownloadEngineState.starting);
    try {
      final data = await dataFolder('downloads');
      final session = '$data/aria2.session';
      final hasSession = await fileExists(session);
      final proc = await spawnProgram(path!, [
        '--enable-rpc',
        '--rpc-listen-all=false',
        '--rpc-listen-port=$port',
        '--rpc-secret=$_secret',
        // Torrents stop sharing the moment they finish.
        '--seed-time=0',
        '--dir=$dir',
        '--continue=true',
        '--max-concurrent-downloads=3',
        '--max-connection-per-server=8',
        '--split=8',
        '--file-allocation=none',
        '--bt-save-metadata=false',
        '--follow-torrent=mem',
        // Downloads survive closing Ink and pick up where they were.
        '--save-session=$session',
        '--save-session-interval=15',
        if (hasSession) '--input-file=$session',
        // aria2 quits by itself if Ink ever goes away without stopping it.
        if (selfPid > 0) '--stop-with-process=$selfPid',
        '--quiet=true',
        ...aria2PlatformArgs,
      ], cwd: data);
      _proc = proc;
      var exited = false;
      unawaited(proc.exitCode.then((code) {
        exited = true;
        if (_proc != proc) return;
        _proc = null;
        _poll?.cancel();
        _set(DownloadEngineState.failed, err: code == 0 ? 'The download engine stopped.' : 'The download engine stopped (exit code $code). Is something else using port $port?');
      }));
      final until = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(until) && !exited) {
        try {
          final v = await call('aria2.getVersion');
          version = v is Map ? v['version'] as String? : null;
          _set(DownloadEngineState.running);
          _schedule(now: true);
          return;
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (!exited) {
        proc.kill();
        _proc = null;
      }
      _set(DownloadEngineState.failed, err: exited ? 'The download engine stopped while starting.' : 'The download engine didn’t answer.');
    } catch (e) {
      _set(DownloadEngineState.failed, err: '$e');
    }
  }

  /// Saves the queue and stops aria2 (downloads continue next time).
  Future<void> stop() async {
    _poll?.cancel();
    if (running) {
      try {
        await call('aria2.saveSession');
        await call('aria2.shutdown');
        await _proc?.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    _proc?.kill();
    _proc = null;
    if (state == DownloadEngineState.running) state = DownloadEngineState.missing;
  }

  /// Uses [dir] for new downloads from now on.
  Future<void> setFolder(String dir) async {
    if (!running) return;
    await call('aria2.changeGlobalOption', [
      {'dir': dir},
    ]);
  }

  // ------------------------------------------------------------- RPC

  /// One JSON-RPC call; the secret goes first.
  Future<Object?> call(String method, [List<Object?> params = const []]) async {
    final body = jsonEncode({
      'jsonrpc': '2.0',
      'id': '${++_id}',
      'method': method,
      'params': ['token:$_secret', ...params],
    });
    final r = await _http
        .send(InkRequest(rpcUrl, method: 'POST', headers: {'Content-Type': 'application/json'}, body: Uint8List.fromList(utf8.encode(body))))
        .timeout(const Duration(seconds: 10));
    final j = r.json();
    if (j is Map && j['error'] is Map) throw InkException('${(j['error'] as Map)['message']}');
    if (!r.ok) throw InkException('The download engine answered HTTP ${r.status}.');
    return j is Map ? j['result'] : null;
  }

  /// Android 10 and older ask before an app may save to the Download folder.
  static Future<void> _mayWrite() async {
    if (onAndroid && !await AndroidNative.allow('downloads')) {
      throw InkException('Ink isn’t allowed to save files.', hint: 'Allow Storage for Ink in Android’s settings.');
    }
  }

  /// Starts a download from a web address or a magnet link. Returns its id.
  ///
  /// [referer] and [userAgent] are sent with the request; when left out, the
  /// matching site rule from [rules] is used.
  /// [headers] are sent as they are (`Cookie: …`, say).
  Future<String> addDownload(String uri, String saveDir, {String? referer, String? userAgent, List<String> headers = const []}) async {
    await _mayWrite();
    final u = uri.trim();
    final ok = u.startsWith('magnet:?') || RegExp(r'^(https?|ftp|sftp)://', caseSensitive: false).hasMatch(u);
    if (!ok) throw InkException('That isn’t a link Ink can download.', hint: 'Paste a web address (https://…) or a magnet link.');
    final rule = ruleFor(u, rules());
    final ref = (referer ?? rule?.referer ?? '').trim(), ua = (userAgent ?? rule?.userAgent ?? '').trim();
    final via = u.startsWith('magnet:') ? null : await proxy();
    final gid = await call('aria2.addUri', [
      [u],
      {
        'dir': saveDir,
        if (ref.isNotEmpty && !u.startsWith('magnet:')) 'referer': ref,
        if (ua.isNotEmpty) 'user-agent': ua,
        if (headers.isNotEmpty && !u.startsWith('magnet:')) 'header': headers,
        'all-proxy': ?via,
      },
    ]);
    _schedule(now: true);
    return '$gid';
  }

  /// Starts a download from the contents of a .torrent file.
  Future<String> addTorrent(Uint8List torrent, String saveDir) async {
    await _mayWrite();
    final gid = await call('aria2.addTorrent', [
      base64Encode(torrent),
      <String>[],
      {'dir': saveDir},
    ]);
    _schedule(now: true);
    return '$gid';
  }

  Future<void> pause(String gid) async {
    await call('aria2.pause', [gid]);
    _schedule(now: true);
  }

  Future<void> resume(String gid) async {
    await call('aria2.unpause', [gid]);
    _schedule(now: true);
  }

  /// Cancels a download and deletes what it had downloaded so far, or clears a
  /// finished one from the list (its files stay).
  Future<void> remove(String gid) async {
    final it = items.where((i) => i.gid == gid).firstOrNull;
    final unfinished = it == null || !it.finished;
    if (it == null || it.running || it.status == DownloadStatus.paused) {
      try {
        await call('aria2.forceRemove', [gid]);
      } catch (_) {}
      // aria2 lets go of the files a moment after it stops.
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    try {
      await call('aria2.removeDownloadResult', [gid]);
    } catch (_) {}
    if (unfinished && it != null) {
      for (final f in it.files) {
        await deleteQuietly(f);
        await deleteQuietly('$f.aria2');
      }
    }
    _schedule(now: true);
  }

  /// Clears finished, failed and cancelled downloads from the list.
  Future<void> clearFinished() async {
    await call('aria2.purgeDownloadResult');
    _schedule(now: true);
  }

  // ------------------------------------------------------------- progress

  static const _keys = [
    'gid', 'status', 'totalLength', 'completedLength', 'downloadSpeed', 'dir', 'files', 'bittorrent', 'infoHash', //
    'errorCode', 'errorMessage', 'followedBy',
  ];

  /// Reads every download from aria2: running, queued and finished.
  Future<List<DownloadItem>> refresh() async {
    final lists = await Future.wait([
      call('aria2.tellActive', [_keys]),
      call('aria2.tellWaiting', [0, 1000, _keys]),
      call('aria2.tellStopped', [0, 1000, _keys]),
    ]);
    final all = [
      for (final l in lists)
        for (final j in (l is List ? l : const []))
          if (j is Map) DownloadItem.fromJson(Map<String, dynamic>.from(j)),
    ];
    // A magnet's metadata step is replaced by the download it leads to.
    final next = all.where((i) => i.followedBy == null || i.followedBy!.isEmpty).toList();
    items = next;
    _updates.add(next);
    notifyListeners();
    return next;
  }

  void _schedule({bool now = false}) {
    _poll?.cancel();
    if (!running) return;
    Future<void> tick() async {
      try {
        await refresh();
      } catch (_) {}
      if (!running) return;
      // Every second while something downloads, every few seconds otherwise.
      _poll = Timer(Duration(seconds: items.any((i) => i.running) ? 1 : 4), tick);
    }

    if (now) {
      tick();
    } else {
      _poll = Timer(const Duration(seconds: 1), tick);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _updates.close();
    super.dispose();
  }
}

String sizeLabel(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
  if (b >= 1 << 10) return '${(b / (1 << 10)).round()} KB';
  return '$b B';
}

String etaLabel(Duration d) {
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}

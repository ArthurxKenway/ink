import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform/android_native.dart';
import 'yt_dlp.dart';

/// yt-dlp's own releases. Ink keeps its own copy, checked against the published
/// SHA-256 sums, in its data folder (`tools/`), and lets yt-dlp update itself.
const _releases = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download';

class YtDlpHostImpl implements YtDlpHost {
  @override
  bool get supported => _asset != null;

  /// The release file for this computer.
  static String? get _asset {
    final arm = Platform.version.contains('arm64') || Platform.version.contains('aarch64');
    if (Platform.isWindows) return arm ? 'yt-dlp_arm64.exe' : 'yt-dlp.exe';
    if (Platform.isLinux) return arm ? 'yt-dlp_linux_aarch64' : 'yt-dlp_linux';
    if (Platform.isMacOS) return 'yt-dlp_macos';
    // The Python code itself, which runs in the Python packed with the app.
    if (onAndroid) return 'yt-dlp';
    return null;
  }

  static Future<File> _file() async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'tools'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp'));
  }

  /// Android: each release has its own file name, so an update never changes the file
  /// that songs being looked up right now are still reading.
  static Future<List<File>> _androidFiles() async {
    final dir = (await _file()).parent;
    final all = [await for (final e in dir.list()) if (e is File && RegExp(r'^yt-dlp-[0-9a-f]{64}$').hasMatch(p.basename(e.path))) e];
    final dates = {for (final f in all) f.path: f.statSync().modified};
    return all..sort((a, b) => dates[b.path]!.compareTo(dates[a.path]!));
  }

  @override
  Future<String?> installed() async {
    if (onAndroid) return (await _androidFiles()).firstOrNull?.path;
    final f = await _file();
    return await f.exists() ? f.path : null;
  }

  @override
  Future<String> install({void Function(double progress)? onProgress}) async {
    final asset = _asset;
    if (asset == null) throw StateError('yt-dlp has no build for this computer.');
    final client = HttpClient()..userAgent = 'Ink';
    try {
      // The checksum first: nothing is kept that doesn't match it.
      final sums = await _getText(client, Uri.parse('$_releases/SHA2-256SUMS'));
      final want = parseSha256Sums(sums)[asset];
      if (want == null) throw StateError('yt-dlp\'s release lists no checksum for $asset.');

      final older = onAndroid ? await _androidFiles() : const <File>[];
      final dest = onAndroid ? File('${(await _file()).path}-$want') : await _file();
      if (onAndroid && await dest.exists()) return dest.path;
      final part = File('${dest.path}.part');
      final req = await client.getUrl(Uri.parse('$_releases/$asset'));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('yt-dlp download failed (HTTP ${res.statusCode})');
      final total = res.contentLength;
      final sink = part.openWrite();
      final hash = _Collect<Digest>();
      final hasher = sha256.startChunkedConversion(hash);
      var got = 0;
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          hasher.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call(got / total);
        }
      } finally {
        await sink.close();
      }
      hasher.close();
      if (hash.events.single.toString() != want) {
        await part.delete();
        throw StateError('The downloaded yt-dlp didn\'t match its checksum, so it was thrown away.');
      }
      if (await dest.exists()) await dest.delete();
      await part.rename(dest.path);
      // The one before this may still be in use; anything older isn't.
      for (final f in older.skip(1)) {
        await f.delete();
      }
      if (!Platform.isWindows && !onAndroid) await Process.run('chmod', ['+x', dest.path]);
      return dest.path;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<bool> update(String exe) async {
    try {
      if (onAndroid) {
        await install();
        return true;
      }
      final r = await Process.run(exe, ['-U', '--no-colors']).timeout(const Duration(minutes: 2));
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  YtRun run(String exe, List<String> args) => onAndroid ? _AndroidRun(args, installed) : _IoRun(exe, args);

  static Future<String> _getText(HttpClient c, Uri u) async {
    final res = await (await c.getUrl(u)).close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode} for $u');
    return utf8.decodeStream(res);
  }
}

/// One call into the app's own Python; see YtDlp.kt and ink_ytdlp.py.
class _AndroidRun implements YtRun {
  _AndroidRun(List<String> args, Future<String?> Function() newest) {
    _start(args, newest);
  }

  static int _ids = 0;
  final int _id = ++_ids;
  final _lines = StreamController<String>();
  final _err = StringBuffer();
  final _done = Completer<int>();
  bool _killed = false;

  Future<void> _start(List<String> args, Future<String?> Function() newest) async {
    final sub = AndroidNative.yt.listen((o) {
      if (o.id != _id) return;
      if (o.line != null) _lines.add(o.line!);
      if (o.error != null) _err.writeln(o.error);
    });
    var code = -1;
    try {
      final exe = await newest();
      if (exe == null) throw StateError('yt-dlp isn’t installed.');
      if (!_killed) code = await AndroidNative.call<int>('ytRun', {'id': _id, 'exe': exe, 'args': args}) ?? -1;
    } catch (e) {
      _err.write('$e');
    }
    await sub.cancel();
    _done.complete(code);
    await _lines.close();
  }

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Future<int> get exitCode => _done.future;
  @override
  String get errors => _err.toString();
  @override
  void kill() {
    _killed = true;
    if (!_done.isCompleted) AndroidNative.call<void>('ytKill', _id);
  }
}

class _IoRun implements YtRun {
  _IoRun(String exe, List<String> args) {
    _start(exe, args);
  }

  final _lines = StreamController<String>();
  final _err = StringBuffer();
  final _done = Completer<int>();
  Process? _proc;
  bool _killed = false;

  Future<void> _start(String exe, List<String> args) async {
    try {
      final proc = await Process.start(exe, args, environment: {'PYTHONIOENCODING': 'utf-8'});
      _proc = proc;
      if (_killed) proc.kill();
      final out = proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_lines.add).asFuture<void>();
      final err = proc.stderr.transform(utf8.decoder).listen(_err.write).asFuture<void>();
      final code = await proc.exitCode;
      await Future.wait([out, err]).catchError((Object _) => <void>[]);
      _done.complete(code);
    } catch (e) {
      _err.write('$e');
      _done.complete(-1);
    }
    await _lines.close();
  }

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Future<int> get exitCode => _done.future;
  @override
  String get errors => _err.toString();
  @override
  void kill() {
    _killed = true;
    _proc?.kill();
  }
}

/// `sha256  name` lines (yt-dlp's SHA2-256SUMS) as name → sum.
Map<String, String> parseSha256Sums(String text) => {
      for (final m in RegExp(r'^([0-9a-fA-F]{64})\s+\*?(\S+)\s*$', multiLine: true).allMatches(text)) m.group(2)!: m.group(1)!.toLowerCase(),
    };

/// Collects what a chunked hash conversion produces.
class _Collect<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T event) => events.add(event);
  @override
  void close() {}
}

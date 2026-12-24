import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../platform/android_native.dart';
import 'app_updater.dart' show UpdateError, UpdateKind, compareVersions;

/// The installer (install.sh on Linux) leaves this file in the folder; its first line is
/// `ink-install <version>`. Copies without it, like the Arch package, don't update themselves.
const installMarker = '.ink-install';

/// Linux: waits for Ink (process $3) to close, unpacks the release $1 and lets its own
/// install.sh put it in $2, which keeps the old copy until the new one is complete.
const linuxUpdate = r'''
i=0
while kill -0 "$3" 2>/dev/null; do
  i=$((i+1)); [ "$i" -gt 120 ] && exit 1
  sleep 0.5
done
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
if tar -xzf "$1" -C "$tmp"; then
  for d in "$tmp"/Ink-*-linux-x64; do
    INK_DEST="$2" sh "$d/install.sh" --update
  done
fi
# Whichever copy is there now.
if [ "$4" = --relaunch ]; then nohup "$2/ink" >/dev/null 2>&1 & fi
''';

class AppUpdateHost {
  AppUpdateHost({String? exeDir, Directory? downloads})
      : _exeDir = exeDir ?? p.dirname(Platform.resolvedExecutable),
        _downloads = downloads ?? Directory(p.join(_cache(), 'ink-update'));
  final String _exeDir;
  final Directory _downloads;

  static String _cache() {
    if (onAndroid) return AndroidNative.cache;
    final env = Platform.environment;
    // Not /tmp: other people on the computer can write there.
    if (Platform.isLinux && env['HOME'] != null) return env['XDG_CACHE_HOME'] ?? p.join(env['HOME']!, '.cache');
    return Directory.systemTemp.path;
  }

  UpdateKind get kind => onAndroid ? UpdateKind.android : (Platform.isLinux ? UpdateKind.linux : UpdateKind.windows);

  Future<bool> metered() async => onAndroid && (await AndroidNative.call<bool>('metered') ?? true);

  String? _marker() {
    if (!Platform.isWindows && !Platform.isLinux) return null;
    final f = File(p.join(_exeDir, installMarker));
    if (!f.existsSync()) return null;
    try {
      final first = f.readAsLinesSync().firstOrNull ?? '';
      return first.startsWith('ink-install ') ? first.substring(12).trim() : '';
    } catch (_) {
      return '';
    }
  }

  late final String? _version = _marker();

  /// On Android, Ink is always installed; Android knows where.
  String? get installDir => onAndroid ? '' : (_version == null ? null : _exeDir);

  String? get installedVersion => onAndroid ? AndroidNative.version : (_version == null || _version.isEmpty) ? null : _version;

  HttpClient _client() => HttpClient()
    ..userAgent = 'Ink-Updater'
    ..connectionTimeout = const Duration(seconds: 20);

  Future<String> getText(Uri url) async {
    final c = _client();
    try {
      final req = await c.getUrl(url);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
      return body;
    } finally {
      c.close(force: true);
    }
  }

  Future<String> download(Uri url, String name, String sha256, void Function(int got, int total) onProgress) async {
    final loopback = url.scheme == 'http' && (url.host == '127.0.0.1' || url.host == 'localhost');
    if (url.scheme != 'https' && !loopback) throw const UpdateError('Updates only download over HTTPS.');
    if (p.basename(name) != name) throw const UpdateError('The installer has an odd name.');
    await _downloads.create(recursive: true);
    final dest = File(p.join(_downloads.path, name));
    // Already here from an earlier run.
    if (await dest.exists() && await _sha(dest) == sha256) return dest.path;
    final part = File('${dest.path}.part');
    final c = _client();
    try {
      final req = await c.getUrl(url);
      req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
      final total = res.contentLength;
      final sink = part.openWrite();
      var got = 0;
      var last = DateTime.now();
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds > 200) {
            last = now;
            onProgress(got, total);
          }
        }
      } finally {
        await sink.close();
      }
      onProgress(got, total);
    } finally {
      c.close(force: true);
    }
    if (await _sha(part) != sha256) {
      await part.delete();
      throw const UpdateError('The download didn’t match its checksum, so Ink deleted it.');
    }
    if (await dest.exists()) await dest.delete();
    await part.rename(dest.path);
    return dest.path;
  }

  Future<String> _sha(File f) async => (await sha256.bind(f.openRead()).first).toString();

  Future<void> runInstaller(String file, String dir, {required bool silent, required bool relaunch}) async {
    if (onAndroid) {
      switch (await AndroidNative.call<String>('installApk', {'file': file, 'silent': silent})) {
        case 'started' || 'skipped':
          return;
        case 'permission':
          throw const UpdateError('Allow Ink to install apps on the screen that opened, then try again.');
        default:
          throw const UpdateError('Android couldn’t open the update.');
      }
    }
    if (Platform.isLinux) {
      await Process.start('/bin/sh', ['-c', linuxUpdate, 'ink-update', file, dir, '$pid', if (relaunch) '--relaunch'], mode: ProcessStartMode.detached);
      return;
    }
    await Process.start(
      file,
      ['--update', '--dir=$dir', if (silent) '--silent', if (relaunch) '--relaunch'],
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> cleanOld(String current) async {
    try {
      if (!await _downloads.exists()) return;
      await for (final e in _downloads.list()) {
        final m = RegExp(r'^(?:InkSetup|Ink)-(.+?)(?:-android-arm64\.apk|-linux-x64\.tar\.gz|\.exe)(\.part)?$', caseSensitive: false).firstMatch(p.basename(e.path));
        if (m == null) continue;
        if (m.group(2) != null || compareVersions(m.group(1)!, current) <= 0) await e.delete();
      }
    } catch (_) {}
  }
}

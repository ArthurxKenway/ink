import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/app_update_host.dart';
import 'package:ink/core/app_update_host_io.dart' as io;
import 'package:ink/core/app_updater.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/platform.dart';
import 'package:path/path.dart' as p;

Map<String, Object?> release(String tag, {String? digest, bool sumFile = false, bool prerelease = false}) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': prerelease,
      'html_url': 'https://github.com/o/r/releases/tag/$tag',
      'body': 'Notes',
      'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'https://example.invalid/notes.txt', 'size': 1},
        {'name': 'InkSetup-${tag.substring(1)}.exe', 'browser_download_url': 'https://example.invalid/setup.exe', 'size': 10, 'digest': ?digest},
        if (sumFile) {'name': 'InkSetup-${tag.substring(1)}.exe.sha256', 'browser_download_url': 'https://example.invalid/setup.exe.sha256', 'size': 80},
      ],
    };

class FakeHost implements AppUpdateHost {
  FakeHost(this.responses);
  final Map<String, String> responses;
  final ran = <String>[];
  String? downloadedSha;
  bool onMobileData = false;
  @override
  UpdateKind kind = UpdateKind.windows;
  @override
  Future<bool> metered() async => onMobileData;
  @override
  String? get installDir => r'C:\Ink';
  @override
  String? get installedVersion => '1.0.0';
  @override
  Future<String> getText(Uri url) async => responses['$url'] ?? (throw const HttpException('HTTP 404'));
  @override
  Future<String> download(Uri url, String name, String sha256, void Function(int, int) onProgress) async {
    downloadedSha = sha256;
    onProgress(5, 10);
    onProgress(10, 10);
    return 'C:/tmp/$name';
  }

  @override
  Future<void> runInstaller(String file, String dir, {required bool silent, required bool relaunch}) async =>
      ran.add('$file $dir silent=$silent relaunch=$relaunch');
  @override
  Future<void> cleanOld(String current) async {}
}

class _MemKv implements KvBackend {
  final m = <String, String>{};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => m[name];
  @override
  Future<void> write(String name, String content) async => m[name] = content;
  @override
  Future<void> delete(String name) async => m.remove(name);
  @override
  Future<List<String>> list(String prefix) async => [];
}

Settings settings() => Settings(Store(_MemKv()));

void main() {
  test('versions compare part by part', () {
    expect(compareVersions('1.0.10', '1.0.9'), 1);
    expect(compareVersions('v1.2', '1.2.0'), 0);
    expect(compareVersions('1.2.0+5', '1.2.0'), 0);
    expect(compareVersions('0.9.9', '1.0.0'), -1);
  });

  test('a release gives its installer and checksum', () {
    final r = parseRelease(release('v1.2.3', digest: 'sha256:${'A' * 64}'))!;
    expect(r.version, '1.2.3');
    expect(r.assetName, 'InkSetup-1.2.3.exe');
    expect(r.sha256, 'a' * 64);
    expect(parseRelease(release('v1.2.3', sumFile: true))!.sha256Url, 'https://example.invalid/setup.exe.sha256');
    expect(parseRelease(release('v1.2.3', prerelease: true)), isNull);
    expect(parseRelease({'tag_name': 'v1', 'assets': []}), isNull);
    expect(parseShaFile('${'b' * 64}  InkSetup-1.2.3.exe\n'), 'b' * 64);
  });

  test('Android takes the APK, Windows the installer', () {
    final both = release('v1.2.3');
    (both['assets'] as List).insert(0, {'name': 'Ink-1.2.3-android-arm64.apk', 'browser_download_url': 'https://example.invalid/a.apk', 'size': 9, 'digest': 'sha256:${'d' * 64}'});
    expect(parseRelease(both)!.assetName, 'InkSetup-1.2.3.exe');
    expect(parseRelease(both, kind: UpdateKind.android)!.assetName, 'Ink-1.2.3-android-arm64.apk');
    expect(parseRelease(both, kind: UpdateKind.android)!.sha256, 'd' * 64);
    expect(parseRelease(release('v1.2.3'), kind: UpdateKind.android), isNull, reason: 'a release without an APK');
  });

  test('Linux takes the archive with a version in its name', () {
    final r = release('v1.2.3');
    (r['assets'] as List).insertAll(0, <Map<String, Object>>[
      for (final n in ['Ink-linux-x64.tar.gz', 'Ink-1.2.3-linux-x64.tar.gz.sha256', 'Ink-1.2.3-linux-x64.tar.gz'])
        {'name': n, 'browser_download_url': 'https://example.invalid/$n', 'size': 9},
    ]);
    final got = parseRelease(r, kind: UpdateKind.linux)!;
    expect(got.assetName, 'Ink-1.2.3-linux-x64.tar.gz');
    expect(got.sha256Url, 'https://example.invalid/Ink-1.2.3-linux-x64.tar.gz.sha256');
  });

  test('Android downloads on Wi-Fi and installs in the background', () async {
    final r = release('v1.1.0');
    (r['assets'] as List).add({'name': 'Ink-1.1.0-android-arm64.apk', 'browser_download_url': 'https://example.invalid/a.apk', 'size': 9, 'digest': 'sha256:${'d' * 64}'});
    final host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(r)})
      ..kind = UpdateKind.android
      ..onMobileData = true;
    final u = AppUpdater(host: host, settings: settings(), repo: 'o/r');
    await u.check();
    expect(u.state, UpdateState.idle, reason: 'mobile data waits for the button');
    expect(u.release?.version, '1.1.0');
    host.onMobileData = false;
    await u.check();
    expect(u.state, UpdateState.ready);
    await u.installInBackground();
    expect(host.ran.single, contains('silent=true'));
    expect(u.state, UpdateState.ready, reason: 'Android may have declined');
    u.installFailed('Different key');
    expect(u.error, 'Different key');
  });

  test('a newer release downloads, then installs on exit', () async {
    final host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(release('v1.1.0', digest: 'sha256:${'c' * 64}'))});
    final u = AppUpdater(host: host, settings: settings(), repo: 'o/r');
    await u.check();
    expect(u.state, UpdateState.ready);
    expect(host.downloadedSha, 'c' * 64);
    await u.onExit();
    expect(host.ran.single, r'C:/tmp/InkSetup-1.1.0.exe C:\Ink silent=true relaunch=false');
  });

  test('restart installs with the window and relaunch', () async {
    final host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(release('v1.1.0', digest: 'sha256:${'c' * 64}'))});
    final u = AppUpdater(host: host, settings: settings(), repo: 'o/r');
    await u.check();
    var closed = false;
    expect(await u.installNow(() async => closed = true), isTrue);
    expect(closed, isTrue);
    expect(host.ran.single, contains('silent=false relaunch=true'));
    await u.onExit(); // Already handed over: nothing runs twice.
    expect(host.ran, hasLength(1));
  });

  test('same version or no checksum does not install', () async {
    var host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(release('v1.0.0', digest: 'sha256:${'c' * 64}'))});
    var u = AppUpdater(host: host, settings: settings(), repo: 'o/r');
    await u.check();
    expect(u.state, UpdateState.upToDate);

    host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(release('v2.0.0'))});
    u = AppUpdater(host: host, settings: settings(), repo: 'o/r');
    await u.check();
    expect(u.state, UpdateState.failed);
    expect(u.error, contains('checksum'));
    await u.onExit();
    expect(host.ran, isEmpty);
  });

  test('with automatic updates off it only reports', () async {
    final host = FakeHost({'https://api.github.com/repos/o/r/releases/latest': jsonEncode(release('v1.1.0', digest: 'sha256:${'c' * 64}'))});
    final s = settings()..autoUpdate = false;
    final u = AppUpdater(host: host, settings: s, repo: 'o/r');
    await u.check();
    expect(u.state, UpdateState.idle);
    expect(u.release?.version, '1.1.0');
    expect(host.downloadedSha, isNull);
  });

  test('the real host downloads, checks the hash and reads the marker', () async {
    final tmp = await Directory.systemTemp.createTemp('ink-upd-test');
    addTearDown(() => tmp.delete(recursive: true));
    final exeDir = Directory(p.join(tmp.path, 'app'))..createSync();
    final host = io.AppUpdateHost(exeDir: exeDir.path, downloads: Directory(p.join(tmp.path, 'dl')));
    expect(host.installDir, isNull);
    File(p.join(exeDir.path, '.ink-install')).writeAsStringSync('ink-install 1.0.0\nink.exe\n');
    final host2 = io.AppUpdateHost(exeDir: exeDir.path, downloads: Directory(p.join(tmp.path, 'dl')));
    expect(host2.installDir, exeDir.path);
    expect(host2.installedVersion, '1.0.0');

    final bytes = List<int>.generate(300000, (i) => i % 251);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      r.response.contentLength = bytes.length;
      r.response.add(bytes);
      r.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/setup.exe');
    final good = sha256.convert(bytes).toString();
    final got = <int>[];
    final f = await host2.download(url, 'InkSetup-1.1.0.exe', good, (g, t) => got.add(g));
    expect(File(f).readAsBytesSync(), bytes);
    expect(got.last, bytes.length);
    await expectLater(host2.download(url, 'InkSetup-1.2.0.exe', 'd' * 64, (_, _) {}), throwsA(isA<UpdateError>()));
    expect(File(p.join(tmp.path, 'dl', 'InkSetup-1.2.0.exe')).existsSync(), isFalse);
    await host2.cleanOld('1.1.0');
    expect(File(f).existsSync(), isFalse);
  });
}

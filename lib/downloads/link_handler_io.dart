import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform/android_native.dart';
import 'incoming_link.dart';

bool get linkHandlerSupported => Platform.isWindows || Platform.isLinux;

/// Held by the first Ink: a second one finds it and passes its links on.
const _lockPort = 6803;
const _hello = 'ink-instance-1';
ServerSocket? _lock;

final _links = StreamController<String>.broadcast();
final List<String> _early = [];

/// Links opened while Ink runs (and the ones it was started with).
Stream<String> get incomingLinks {
  // Deliver anything that arrived before the shell was listening.
  return Stream.multi((c) {
    for (final l in _early) {
      c.add(l);
    }
    _early.clear();
    final sub = _links.stream.listen(c.add);
    c.onCancel = sub.cancel;
  });
}

void _emit(String link) => _links.hasListener ? _links.add(link) : _early.add(link);

Future<Directory> _inbox() async {
  final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'inbox'));
  await d.create(recursive: true);
  return d;
}

/// If another Ink is already open, gives it this launch's links and quits;
/// otherwise keeps them for this one.
Future<void> handOffIfRunning(List<String> args) async {
  final links = [for (final a in args) ?parseIncomingLink(a)];
  if (!linkHandlerSupported) return;
  try {
    _lock = await ServerSocket.bind(InternetAddress.loopbackIPv4, _lockPort);
    _lock!.listen((s) {
      s.write('$_hello\n');
      s.close();
    });
  } catch (_) {
    // Something holds the port: is it Ink?
    if (await _isInk()) {
      final inbox = await _inbox();
      for (final (i, l) in links.indexed) {
        final f = File(p.join(inbox.path, '${DateTime.now().microsecondsSinceEpoch}-$i.tmp'));
        await f.writeAsString(l);
        await f.rename(f.path.replaceAll('.tmp', '.link'));
      }
      exit(0);
    }
    // Not Ink: carry on, just without handing links between windows.
  }
  links.forEach(_emit);
}

Future<bool> _isInk() async {
  try {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, _lockPort, timeout: const Duration(seconds: 2));
    final line = await s.cast<List<int>>().transform(utf8.decoder).join().timeout(const Duration(seconds: 2));
    s.destroy();
    return line.trim() == _hello;
  } catch (_) {
    return false;
  }
}

/// Picks up links that later launches leave for this Ink.
void startLinkInbox() {
  if (onAndroid) {
    // Android hands links to the app itself: the ones it was opened with, then later ones.
    void take(String l) {
      final link = l.startsWith(torrentFileLink) ? l : parseIncomingLink(l);
      if (link != null) _emit(link);
    }

    AndroidNative.links.listen(take);
    unawaited(AndroidNative.firstLinks().then((l) => l.forEach(take)));
    return;
  }
  if (!linkHandlerSupported || _lock == null) return;
  unawaited(() async {
    final inbox = await _inbox();
    Future<void> take(File f) async {
      if (!f.path.endsWith('.link')) return;
      try {
        final l = parseIncomingLink(await f.readAsString());
        await f.delete();
        if (l != null) _emit(l);
      } catch (_) {}
    }

    // Leftovers from when Ink wasn't running are old: don't pop them up now.
    await for (final f in inbox.list()) {
      try {
        await f.delete();
      } catch (_) {}
    }
    inbox.watch(events: FileSystemEvent.create | FileSystemEvent.move).listen((e) {
      final path = e is FileSystemMoveEvent ? (e.destination ?? e.path) : e.path;
      take(File(path));
    });
  }());
}

// ------------------------------------------------------------- registering

class LinkStatus {
  const LinkStatus({this.ink = false, this.magnet = false, this.magnetElsewhere = false});

  /// `ink://` links open Ink.
  final bool ink;

  /// `magnet:` links open Ink.
  final bool magnet;

  /// Windows has a default app chosen for magnet links that isn't Ink; only you
  /// can change that, in Settings → Default apps.
  final bool magnetElsewhere;
}

String get _exe => Platform.resolvedExecutable;
String get _command => '"$_exe" "%1"';
const _classes = r'HKCU\Software\Classes';
const _userChoice = r'HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\magnet\UserChoice';
final _desktopFile = p.join(Platform.environment['HOME'] ?? '', '.local', 'share', 'applications', 'ink-links.desktop');

Future<String?> _regValue(String key, [String? name]) async {
  final r = await Process.run('reg', ['query', key, if (name == null) '/ve' else ...['/v', name]]);
  if (r.exitCode != 0) return null;
  final line = '${r.stdout}'.split('\n').firstWhere((l) => l.contains('REG_'), orElse: () => '');
  final m = RegExp(r'REG_\w+\s+(.*)$').firstMatch(line.trim());
  return m?.group(1)?.trim();
}

Future<void> _reg(String key, String? name, String value) async {
  final r = await Process.run('reg', ['add', key, if (name == null) '/ve' else ...['/v', name], '/d', value, '/f']);
  if (r.exitCode != 0) throw Exception('Couldn’t write $key: ${r.stderr}');
}

Future<LinkStatus> linkStatus() async {
  if (Platform.isWindows) {
    final ink = (await _regValue('$_classes\\ink\\shell\\open\\command'))?.contains(_exe) ?? false;
    final choice = await _regValue(_userChoice, 'ProgId');
    final bool magnet;
    if (choice != null) {
      magnet = choice == 'Ink.Magnet';
    } else {
      magnet = (await _regValue('$_classes\\magnet\\shell\\open\\command'))?.contains(_exe) ?? false;
    }
    return LinkStatus(ink: ink, magnet: magnet, magnetElsewhere: choice != null && choice != 'Ink.Magnet');
  }
  if (Platform.isLinux) {
    Future<bool> isOurs(String scheme) async {
      try {
        final r = await Process.run('xdg-mime', ['query', 'default', 'x-scheme-handler/$scheme']);
        return '${r.stdout}'.trim() == 'ink-links.desktop';
      } catch (_) {
        return false;
      }
    }

    return LinkStatus(ink: await isOurs('ink'), magnet: await isOurs('magnet'));
  }
  return const LinkStatus();
}

/// Makes `ink://` and `magnet:` links open Ink, for this user only. Returns
/// whether Ink created the `magnet` key itself (so turning it off can remove it).
Future<bool> registerLinks() async {
  if (Platform.isWindows) {
    // ink:// is Ink's own.
    await _reg('$_classes\\ink', null, 'URL:Ink link');
    await _reg('$_classes\\ink', 'URL Protocol', '');
    await _reg('$_classes\\ink\\DefaultIcon', null, '"$_exe",0');
    await _reg('$_classes\\ink\\shell\\open\\command', null, _command);
    // magnet: Ink offers itself, so it shows in Settings → Default apps …
    await _reg('$_classes\\Ink.Magnet', null, 'URL:Magnet link');
    await _reg('$_classes\\Ink.Magnet', 'URL Protocol', '');
    await _reg('$_classes\\Ink.Magnet\\DefaultIcon', null, '"$_exe",0');
    await _reg('$_classes\\Ink.Magnet\\shell\\open\\command', null, _command);
    await _reg(r'HKCU\Software\Ink\Capabilities', 'ApplicationName', 'Ink');
    await _reg(r'HKCU\Software\Ink\Capabilities', 'ApplicationDescription', 'Anime, novels, games and downloads');
    await _reg(r'HKCU\Software\Ink\Capabilities\URLAssociations', 'magnet', 'Ink.Magnet');
    await _reg(r'HKCU\Software\RegisteredApplications', 'Ink', r'Software\Ink\Capabilities');
    // … and takes them directly when no other app was chosen for them.
    final hadKey = await _regValue('$_classes\\magnet') != null || await _regValue('$_classes\\magnet\\shell\\open\\command') != null;
    if (await _regValue(_userChoice, 'ProgId') == null && !hadKey) {
      await _reg('$_classes\\magnet', null, 'URL:Magnet link');
      await _reg('$_classes\\magnet', 'URL Protocol', '');
      await _reg('$_classes\\magnet\\shell\\open\\command', null, _command);
      return true;
    }
    return false;
  }
  if (Platform.isLinux) {
    final f = File(_desktopFile);
    await f.parent.create(recursive: true);
    await f.writeAsString('''[Desktop Entry]
Type=Application
Name=Ink
Comment=Download links with Ink
Exec="$_exe" %u
Terminal=false
NoDisplay=true
MimeType=x-scheme-handler/ink;x-scheme-handler/magnet;
''');
    for (final s in ['ink', 'magnet']) {
      await Process.run('xdg-mime', ['default', 'ink-links.desktop', 'x-scheme-handler/$s']);
    }
    try {
      await Process.run('update-desktop-database', [f.parent.path]);
    } catch (_) {}
  }
  return false;
}

/// Stops links opening Ink.
Future<void> unregisterLinks({required bool removeMagnetKey}) async {
  if (Platform.isWindows) {
    for (final k in ['$_classes\\ink', '$_classes\\Ink.Magnet', r'HKCU\Software\Ink', if (removeMagnetKey) '$_classes\\magnet']) {
      await Process.run('reg', ['delete', k, '/f']);
    }
    await Process.run('reg', ['delete', r'HKCU\Software\RegisteredApplications', '/v', 'Ink', '/f']);
    return;
  }
  if (Platform.isLinux) {
    try {
      await File(_desktopFile).delete();
      await Process.run('update-desktop-database', [p.dirname(_desktopFile)]);
    } catch (_) {}
  }
}

Future<void> openDefaultAppsSettings() async {
  if (Platform.isWindows) await Process.run('cmd', ['/c', 'start', '', 'ms-settings:defaultapps']);
}

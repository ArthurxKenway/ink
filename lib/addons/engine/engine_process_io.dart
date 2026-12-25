import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../platform/android_native.dart';

/// A running engine process.
class EngineProcess {
  EngineProcess(this._proc, this.logs);
  final Process _proc;
  final List<String> logs;
  Future<int> get exitCode => _proc.exitCode;
  void kill() => _proc.kill();
}

bool get engineSupported => onAndroid || Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// The engine file name for this computer, as TorrServer's releases name them.
String engineFileName() {
  final arm = (Platform.version.contains('arm64') || Platform.version.contains('aarch64'));
  final arch = arm ? 'arm64' : 'amd64';
  if (Platform.isWindows) return 'TorrServer-windows-$arch.exe';
  if (Platform.isMacOS) return 'TorrServer-darwin-$arch';
  return 'TorrServer-linux-$arch';
}

/// Android only starts programs that came in the APK, unpacked under names like `libaria2c.so`.
Future<String?> _packed(String name) async {
  final f = File(p.join(AndroidNative.libs, 'lib$name.so'));
  return await f.exists() ? f.path : null;
}

/// Looks for the engine beside the app: `engine/` next to the executable (Windows, Linux),
/// or `Resources/engine` in the macOS bundle. Any `TorrServer*` file there counts.
Future<String?> findEngine() async {
  if (onAndroid) return _packed('torrserver');
  final exeDir = p.dirname(Platform.resolvedExecutable);
  final dirs = [
    p.join(exeDir, 'engine'),
    if (Platform.isMacOS) p.join(exeDir, '..', 'Resources', 'engine'),
  ];
  for (final d in dirs) {
    final exact = File(p.join(d, engineFileName()));
    if (await exact.exists()) return exact.path;
    final dir = Directory(d);
    if (!await dir.exists()) continue;
    await for (final f in dir.list()) {
      final name = p.basename(f.path).toLowerCase();
      if (f is File && name.startsWith('torrserver') && (Platform.isWindows ? name.endsWith('.exe') : !name.contains('.'))) return f.path;
    }
  }
  return null;
}

/// Starts the engine on [port] with its settings and cache in Ink's own data folder.
/// It runs without a window; its output is kept for Settings.
Future<EngineProcess> spawnEngine(String exe, int port) async {
  final data = Directory(p.join((await getApplicationSupportDirectory()).path, 'engine'));
  await data.create(recursive: true);
  if (!Platform.isWindows && !onAndroid) {
    // A copied or unzipped file may have lost its executable bit.
    await Process.run('chmod', ['+x', exe]);
  }
  // Only this computer may reach it: TorrServer otherwise listens on every network.
  final proc = await Process.start(
    exe,
    ['--port', '$port', '--ip', '127.0.0.1', '--path', data.path, '--logpath', p.join(data.path, 'engine.log')],
    workingDirectory: data.path,
  );
  final logs = <String>[];
  void keep(String l) {
    logs.add(l);
    if (logs.length > 200) logs.removeAt(0);
  }

  proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(keep, onError: (_) {});
  proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(keep, onError: (_) {});
  return EngineProcess(proc, logs);
}

// ------------------------------------------------------------- shared helpers

/// A bundled program in `engine/` beside the app, by exact name (with `.exe` on Windows);
/// on Linux and macOS, else one on the PATH.
Future<String?> findBundled(String name) async {
  if (onAndroid) return _packed(name);
  final exeDir = p.dirname(Platform.resolvedExecutable);
  final file = Platform.isWindows ? '$name.exe' : name;
  for (final d in [p.join(exeDir, 'engine'), if (Platform.isMacOS) p.join(exeDir, '..', 'Resources', 'engine')]) {
    final f = File(p.join(d, file));
    if (await f.exists()) return f.path;
  }
  // Linux and macOS: the one the system package manager installed.
  if (!Platform.isWindows) {
    for (final d in (Platform.environment['PATH'] ?? '/usr/bin:/usr/local/bin').split(':')) {
      if (d.isEmpty) continue;
      final f = File(p.join(d, name));
      if (await f.exists()) return f.path;
    }
  }
  return null;
}

/// Starts a program with no window, keeping its last output lines.
Future<EngineProcess> spawnProgram(String exe, List<String> args, {String? cwd}) async {
  if (!Platform.isWindows && !onAndroid) await Process.run('chmod', ['+x', exe]);
  final proc = await Process.start(exe, args, workingDirectory: cwd);
  final logs = <String>[];
  void keep(String l) {
    logs.add(l);
    if (logs.length > 200) logs.removeAt(0);
  }

  proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(keep, onError: (_) {});
  proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(keep, onError: (_) {});
  return EngineProcess(proc, logs);
}

/// A folder in Ink's own data, created if needed.
Future<String> dataFolder(String name) async {
  final d = Directory(p.join((await getApplicationSupportDirectory()).path, name));
  await d.create(recursive: true);
  return d.path;
}

/// `Downloads/Ink` in your home folder.
String defaultDownloadDir() {
  if (onAndroid) return p.join(AndroidNative.downloads, 'Ink');
  final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? Directory.current.path;
  return p.join(home, 'Downloads', 'Ink');
}

/// Options aria2 needs on Android, which has no resolver settings file and keeps its
/// trusted certificates where aria2 doesn't look.
List<String> get aria2PlatformArgs => [
      if (onAndroid) '--async-dns=false',
      if (onAndroid && AndroidNative.certificates != null) '--ca-certificate=${AndroidNative.certificates}',
    ];

int get selfPid => pid;

Future<bool> fileExists(String path) => File(path).exists();

/// Writes a small file to the temporary folder. Null if that isn't possible.
Future<String?> writeTemp(String name, String text) async {
  try {
    return (await File('${Directory.systemTemp.path}${Platform.pathSeparator}$name').writeAsString(text, flush: true)).path;
  } catch (_) {
    return null;
  }
}

/// Deletes a file if it's there; never throws.
Future<void> deleteQuietly(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

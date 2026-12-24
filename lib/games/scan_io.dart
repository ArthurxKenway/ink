import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../platform/android_native.dart';
import 'game.dart';

/// Finding and starting games works on Windows and Linux.
bool get gamesSupported => onAndroid || Platform.isWindows || Platform.isLinux;

String get _home => Platform.environment['HOME'] ?? '';

ImageProvider? localImage(String path) => File(path).existsSync() ? FileImage(File(path)) : null;

Future<String?> _reg(List<String> args) async {
  try {
    final r = await Process.run('reg', ['query', ...args]);
    return r.exitCode == 0 ? r.stdout as String : null;
  } catch (_) {
    return null;
  }
}

Future<String?> steamRoot() async {
  if (Platform.isLinux) {
    for (final c in [
      '$_home/.local/share/Steam',
      '$_home/.steam/steam',
      '$_home/.steam/root',
      '$_home/.var/app/com.valvesoftware.Steam/.local/share/Steam',
    ]) {
      if (Directory(p.join(c, 'steamapps')).existsSync()) return Directory(c).resolveSymbolicLinksSync();
    }
    return null;
  }
  final out = await _reg([r'HKCU\Software\Valve\Steam', '/v', 'SteamPath']);
  final m = out == null ? null : RegExp(r'SteamPath\s+REG_SZ\s+(.+)').firstMatch(out);
  final path = m?.group(1)?.trim().replaceAll('/', r'\');
  for (final c in [?path, r'C:\Program Files (x86)\Steam', r'C:\Program Files\Steam']) {
    if (Directory(c).existsSync()) return c;
  }
  return null;
}

/// The games installed on this phone: apps their makers marked as games.
Future<List<Game>> _scanAndroid() async {
  final icons = Directory(p.join((await getApplicationSupportDirectory()).path, 'data', 'game-icons'));
  final l = await AndroidNative.call<List<Object?>>('games', icons.path) ?? const [];
  return [
    for (final g in l.whereType<Map>())
      Game(id: 'android:${g['id']}', source: GameSource.android, name: '${g['name']}', cover: g['icon'] as String?),
  ];
}

/// Every game installed through Steam, Epic or GOG.
Future<List<Game>> scanInstalled() async {
  final out = <Game>[];
  for (final f in onAndroid ? [_scanAndroid] : Platform.isLinux ? [_scanSteam, _scanHeroic] : [_scanSteam, _scanEpic, _scanGog]) {
    try {
      out.addAll(await f());
    } catch (_) {}
  }
  return out;
}

Future<List<Game>> _scanSteam() async {
  final root = await steamRoot();
  if (root == null) return const [];
  final libs = <String>{root};
  String norm(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return path;
    }
  }
  final lf = File(p.join(root, 'steamapps', 'libraryfolders.vdf'));
  if (lf.existsSync()) {
    final v = parseVdf(await lf.readAsString());
    final folders = vdfPath(v, ['libraryfolders']);
    if (folders is Map) {
      for (final f in folders.values) {
        final path = f is Map ? vdfPath(f, ['path']) : f;
        if (path is String && Directory(path).existsSync()) libs.add(norm(path));
      }
    }
  }
  final play = await _steamPlaytime(root);
  final cache = Directory(p.join(root, 'appcache', 'librarycache'));
  final games = <Game>[];
  final seen = <int>{};
  for (final lib in libs) {
    final apps = Directory(p.join(lib, 'steamapps'));
    if (!apps.existsSync()) continue;
    for (final f in apps.listSync().whereType<File>()) {
      final base = p.basename(f.path);
      if (!base.startsWith('appmanifest_') || !base.endsWith('.acf')) continue;
      final v = vdfPath(parseVdf(await f.readAsString()), ['AppState']);
      if (v is! Map) continue;
      final id = int.tryParse('${vdfPath(v, ['appid'])}');
      final name = vdfPath(v, ['name']) as String?;
      if (id == null || name == null || isSteamTool(id, name) || !seen.add(id)) continue;
      final dir = vdfPath(v, ['installdir']) as String?;
      final art = _steamArt(cache, id);
      final pt = play[id];
      final last = int.tryParse('${vdfPath(v, ['LastPlayed']) ?? ''}') ?? 0;
      final lastAt = pt?.$2 ?? (last > 0 ? DateTime.fromMillisecondsSinceEpoch(last * 1000) : null);
      games.add(Game(
        id: 'steam:$id',
        source: GameSource.steam,
        name: name,
        steamAppId: id,
        installDir: dir == null ? null : p.join(lib, 'steamapps', 'common', dir),
        launchUri: 'steam://rungameid/$id',
        cover: art['cover'],
        hero: art['hero'],
        logo: art['logo'],
        header: art['header'],
        platformMinutes: pt?.$1 ?? 0,
        lastPlayed: lastAt,
      ));
    }
  }
  return games;
}

/// Steam keeps its pictures under appcache/librarycache, in a folder per game
/// (newer clients) or flat as `<id>_library_600x900.jpg` (older ones).
Map<String, String> _steamArt(Directory cache, int id) {
  final found = <String, String>{};
  void take(String key, String path) => found.putIfAbsent(key, () => path);
  final dir = Directory(p.join(cache.path, '$id'));
  final files = <File>[
    if (dir.existsSync()) ...dir.listSync(recursive: true).whereType<File>(),
    for (final n in ['library_600x900.jpg', 'library_hero.jpg', 'logo.png', 'header.jpg', 'library_header.jpg'])
      if (File(p.join(cache.path, '${id}_$n')).existsSync()) File(p.join(cache.path, '${id}_$n')),
  ];
  for (final f in files) {
    final n = p.basename(f.path).replaceFirst('${id}_', '');
    if (n.startsWith('library_600x900') || n.startsWith('library_capsule')) take('cover', f.path);
    if (n == 'library_hero.jpg') take('hero', f.path);
    if (n == 'logo.png') take('logo', f.path);
    if (n == 'library_header.jpg' || n == 'header.jpg') take('header', f.path);
  }
  return found;
}

/// Minutes played and last played, per app, from every Steam account on this PC.
Future<Map<int, (int, DateTime?)>> _steamPlaytime(String root) async {
  final out = <int, (int, DateTime?)>{};
  final users = Directory(p.join(root, 'userdata'));
  if (!users.existsSync()) return out;
  for (final u in users.listSync().whereType<Directory>()) {
    final f = File(p.join(u.path, 'config', 'localconfig.vdf'));
    if (!f.existsSync()) continue;
    try {
      final apps = vdfPath(parseVdf(await f.readAsString()), ['UserLocalConfigStore', 'Software', 'Valve', 'Steam', 'apps']);
      if (apps is! Map) continue;
      apps.forEach((k, v) {
        final id = int.tryParse(k as String);
        if (id == null || v is! Map) return;
        final mins = int.tryParse('${vdfPath(v, ['Playtime']) ?? 0}') ?? 0;
        final last = int.tryParse('${vdfPath(v, ['LastPlayed']) ?? 0}') ?? 0;
        final lastAt = last > 0 ? DateTime.fromMillisecondsSinceEpoch(last * 1000) : null;
        final prev = out[id];
        final pm = prev?.$1 ?? 0;
        final pl = prev?.$2;
        out[id] = (pm > mins ? pm : mins, pl == null || (lastAt != null && lastAt.isAfter(pl)) ? lastAt : pl);
      });
    } catch (_) {}
  }
  return out;
}

Future<List<Game>> _scanEpic() async {
  final dir = Directory(r'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests');
  if (!dir.existsSync()) return const [];
  final games = <Game>[];
  for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.item'))) {
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final cats = List<String>.from(j['AppCategories'] ?? const []);
      if (j['bIsApplication'] == false || cats.contains('plugins') || cats.contains('engines')) continue;
      final app = j['AppName'] as String?;
      final name = j['DisplayName'] as String?;
      if (app == null || name == null) continue;
      final ns = j['CatalogNamespace'] ?? j['MainGameCatalogNamespace'];
      final item = j['CatalogItemId'] ?? j['MainGameCatalogItemId'];
      final loc = j['InstallLocation'] as String?;
      final exe = j['LaunchExecutable'] as String?;
      games.add(Game(
        id: 'epic:$app',
        source: GameSource.epic,
        name: name,
        installDir: loc,
        exe: loc != null && exe != null && exe.isNotEmpty ? p.join(loc, exe) : null,
        launchUri: 'com.epicgames.launcher://apps/${Uri.encodeComponent('$ns:$item:$app')}?action=launch&silent=true',
      ));
    } catch (_) {}
  }
  return games;
}

/// Epic games installed through Heroic Games Launcher (the usual way on Linux).
Future<List<Game>> _scanHeroic() async {
  final games = <Game>[];
  for (final base in ['$_home/.config/heroic', '$_home/.var/app/com.heroicgameslauncher.hgl/config/heroic']) {
    final f = File(p.join(base, 'legendaryConfig', 'legendary', 'installed.json'));
    if (!f.existsSync()) continue;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      for (final v in j.values.whereType<Map>()) {
        final app = v['app_name'] as String?;
        final name = v['title'] as String?;
        if (app == null || name == null || v['is_dlc'] == true || games.any((g) => g.id == 'epic:$app')) continue;
        final dir = v['install_path'] as String?;
        final exe = v['executable'] as String?;
        games.add(Game(
          id: 'epic:$app',
          source: GameSource.epic,
          name: name,
          installDir: dir,
          exe: dir != null && exe != null && exe.isNotEmpty ? p.join(dir, exe) : null,
          launchUri: 'heroic://launch?appName=${Uri.encodeQueryComponent(app)}&runner=legendary',
        ));
      }
    } catch (_) {}
  }
  return games;
}

Future<List<Game>> _scanGog() async {
  final games = <Game>[];
  for (final key in [r'HKLM\SOFTWARE\WOW6432Node\GOG.com\Games', r'HKLM\SOFTWARE\GOG.com\Games']) {
    final out = await _reg([key, '/s']);
    if (out == null) continue;
    for (final block in out.split(RegExp(r'\r?\n(?=HKEY_)'))) {
      final vals = <String, String>{};
      for (final m in RegExp(r'^[ \t]+(\w+)[ \t]+REG_\w+[ \t]*([^\r\n]*)', multiLine: true).allMatches(block)) {
        vals[m[1]!.toLowerCase()] = m[2]!.trim();
      }
      final id = vals['gameid'];
      final name = vals['gamename'];
      if (id == null || name == null || (vals['dependson'] ?? '').isNotEmpty) continue;
      if (games.any((g) => g.id == 'gog:$id')) continue;
      final exe = vals['exe'] ?? vals['launchcommand'];
      games.add(Game(
        id: 'gog:$id',
        source: GameSource.gog,
        name: name,
        exe: exe,
        args: (vals['launchparam'] ?? '').isEmpty ? null : vals['launchparam'],
        workingDir: vals['workingdir'],
        installDir: vals['path'],
      ));
    }
  }
  return games;
}

/// Asks for a program to add as a game.
Future<Game?> pickGameExe({String? initialDirectory}) async {
  final f = await openFile(initialDirectory: initialDirectory, acceptedTypeGroups: [
    Platform.isWindows ? const XTypeGroup(label: 'Programs', extensions: ['exe', 'lnk', 'bat', 'url']) : const XTypeGroup(label: 'Programs'),
  ]);
  if (f == null) return null;
  final dir = p.dirname(f.path);
  var name = p.basenameWithoutExtension(f.path);
  // "launcher.exe" says little: use the folder's name instead.
  if (RegExp(r'^(launcher|start|game|play|run|bin|win64|x64)', caseSensitive: false).hasMatch(name)) {
    final parent = p.basename(dir);
    name = RegExp(r'^(bin|win64|x64|binaries)$', caseSensitive: false).hasMatch(parent) ? p.basename(p.dirname(dir)) : parent;
  }
  return Game(id: 'exe:${f.path.toLowerCase()}', source: GameSource.manual, name: name, exe: f.path, workingDir: dir, installDir: dir);
}

/// Starts a game: through its store when it has one, otherwise its program directly.
Future<void> launchGame(Game g) async {
  if (onAndroid) {
    if (g.source == GameSource.android && await AndroidNative.call<bool>('launch', g.id.substring('android:'.length)) == true) return;
    throw StateError(g.source == GameSource.android ? 'That game isn’t installed any more.' : 'That game is on your PC. Ink can only start games installed on this phone.');
  }
  if (g.launchUri != null) {
    final ok = await launchUrl(Uri.parse(g.launchUri!));
    if (ok) return;
  }
  final exe = g.exe;
  if (exe == null) throw StateError('Ink doesn’t know how to start this game.');
  final args = g.args == null ? const <String>[] : _splitArgs(g.args!);
  final ext = p.extension(exe).toLowerCase();
  final cwd = g.workingDir ?? p.dirname(exe);
  if (Platform.isLinux) {
    final (cmd, cmdArgs) = switch (ext) {
      '.desktop' => ('gio', ['launch', exe, ...args]),
      '.sh' => ('bash', [exe, ...args]),
      '.exe' => ('wine', [exe, ...args]),
      _ => (exe, args),
    };
    await Process.start(cmd, cmdArgs, workingDirectory: cwd, mode: ProcessStartMode.detached);
    return;
  }
  if (ext == '.exe') {
    await Process.start(exe, args, workingDirectory: g.workingDir ?? p.dirname(exe), mode: ProcessStartMode.detached);
  } else {
    // Shortcuts, scripts and links: let Windows open them.
    await Process.start('cmd', ['/c', 'start', '', exe, ...args], workingDirectory: g.workingDir ?? p.dirname(exe), mode: ProcessStartMode.detached);
  }
}

List<String> _splitArgs(String s) => [for (final m in RegExp(r'"([^"]*)"|(\S+)').allMatches(s)) m[1] ?? m[2]!];

/// Whether any program from the game's folder is running.
Future<bool> gameRunning(Game g) async {
  final dir = g.installDir;
  if (dir == null || dir.length < 4) return false;
  if (Platform.isLinux) return _runningLinux(dir);
  try {
    final esc = dir.replaceAll("'", "''");
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "@(Get-Process | Where-Object { \$_.Path -and \$_.Path.StartsWith('$esc', [StringComparison]::OrdinalIgnoreCase) }).Count",
    ]);
    return (int.tryParse((r.stdout as String).trim()) ?? 0) > 0;
  } catch (_) {
    return false;
  }
}

/// Re-reads Steam's playtime (it updates its files when a game closes).
Future<Map<int, (int, DateTime?)>> steamPlaytime() async {
  final root = await steamRoot();
  return root == null ? const {} : _steamPlaytime(root);
}

Future<void> openFolder(String path) async {
  if (onAndroid) {
    await AndroidNative.open(path);
    return;
  }
  if (!Directory(path).existsSync()) return;
  await Process.run(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [path]);
}

/// Looks through /proc for a process started from [dir]. Games under Proton show
/// up as Wine processes whose command line holds the path (as Z:\path\to\game).
bool _runningLinux(String dir) {
  final want = dir.endsWith('/') ? dir : '$dir/';
  final wine = 'z:${want.replaceAll('/', r'\')}'.toLowerCase();
  try {
    for (final e in Directory('/proc').listSync(followLinks: false)) {
      final pid = p.basename(e.path);
      if (int.tryParse(pid) == null) continue;
      try {
        final cmd = File('/proc/$pid/cmdline').readAsBytesSync();
        if (cmd.isEmpty) continue;
        final s = utf8.decode(cmd, allowMalformed: true).replaceAll('\u0000', ' ');
        if (s.contains(want) || s.toLowerCase().contains(wine)) return true;
      } catch (_) {}
    }
  } catch (_) {}
  return false;
}

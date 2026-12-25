import 'dart:math' as math;

import 'pc/pc_tuning.dart';

/// Where a game came from.
enum GameSource {
  steam('Steam'),
  epic('Epic'),
  gog('GOG'),
  android('On this phone'),
  pc('PC game'),
  manual('Added by you');

  const GameSource(this.label);
  final String label;
}

/// Your list status for a game.
enum GameStatus {
  playing('Playing'),
  completed('Completed'),
  backlog('Backlog'),
  paused('On hold'),
  dropped('Dropped'),
  wishlist('Wishlist');

  const GameStatus(this.label);
  final String label;

  static GameStatus? byName(String? n) => GameStatus.values.where((s) => s.name == n).firstOrNull;
}

/// One game on this PC (or one you keep on your list).
class Game {
  Game({
    required this.id,
    required this.source,
    required this.name,
    this.exe,
    this.args,
    this.workingDir,
    this.installDir,
    this.launchUri,
    this.steamAppId,
    this.cover,
    this.hero,
    this.logo,
    this.header,
    this.summary,
    this.developer,
    this.genres = const [],
    this.released,
    this.artChecked = false,
    this.installed = true,
    this.hidden = false,
    this.playMinutes = 0,
    this.platformMinutes = 0,
    this.lastPlayed,
    DateTime? addedAt,
    this.status,
    this.score,
    this.startedAt,
    this.finishedAt,
    this.notes = '',
    this.myName,
    this.myCover,
    this.myHero,
    this.myLogo,
    this.heroY = -1,
    this.dim = 0,
    this.accent,
    this.textTitle = false,
    PcSettings? pcSettings,
  }) : addedAt = addedAt ?? DateTime.now(),
        pcSettings = pcSettings ?? PcSettings();

  /// Stable id: `steam:1091500`, `gog:1698970154`, `epic:<AppName>`, `exe:<path>`,
  /// `pc:<path>` (a Windows game on a phone).
  final String id;
  final GameSource source;
  String name;

  // How to start it.
  String? exe;
  String? args;
  String? workingDir;
  String? installDir;
  String? launchUri;

  /// A Steam app id, also used to find art for games from other stores.
  int? steamAppId;

  // Pictures: local paths or web addresses.
  String? cover; // portrait
  String? hero; // wide backdrop
  String? logo;
  String? header; // landscape capsule

  String? summary;
  String? developer;
  List<String> genres;
  String? released;

  /// Whether we've already looked up art and details online.
  bool artChecked;

  bool installed;
  bool hidden;

  /// Minutes Ink saw it running.
  int playMinutes;

  /// Minutes the store's own launcher reports (Steam).
  int platformMinutes;
  DateTime? lastPlayed;
  final DateTime addedAt;

  // Your list.
  GameStatus? status;
  int? score;
  DateTime? startedAt;
  DateTime? finishedAt;
  String notes;

  // Your own look for the game (set on its page with Customize). Kept apart from
  // the art and name a scan finds, so a rescan never undoes them.
  String? myName;
  String? myCover;
  String? myHero; // the background across the top of its page
  String? myLogo;

  /// Which part of the background shows: -1 its top, 0 its middle, 1 its foot.
  double heroY;

  /// How much darker the background is drawn, 0 to .8.
  double dim;

  /// The Play button's colour (ARGB), or null for green.
  int? accent;

  /// Shows the name in big letters instead of the logo.
  bool textTitle;

  /// How it runs on a phone, for [GameSource.pc].
  PcSettings pcSettings;

  /// You added it, so a scan neither finds nor loses it.
  bool get addedByYou => source == GameSource.manual || source == GameSource.pc;

  String get title => myName?.trim().isNotEmpty == true ? myName!.trim() : name;
  String? get coverArt => myCover ?? cover;
  String? get heroArt => myHero ?? hero;
  String? get logoArt => myLogo ?? logo;
  bool get customized => myName != null || myCover != null || myHero != null || myLogo != null || heroY != -1 || dim != 0 || accent != null || textTitle;

  /// Back to what Ink found.
  void resetLook() {
    myName = myCover = myHero = myLogo = null;
    heroY = -1;
    dim = 0;
    accent = null;
    textTitle = false;
  }

  int get minutes => math.max(playMinutes, platformMinutes);

  GameStatus get listStatus => status ?? (minutes > 0 ? GameStatus.playing : GameStatus.backlog);

  /// "12.5 hours", "40 minutes", or null when never played.
  String? get playtimeLabel {
    final m = minutes;
    if (m <= 0) return null;
    if (m < 60) return '$m minutes';
    final h = m / 60;
    return '${h < 10 ? h.toStringAsFixed(1) : h.round()} hours';
  }

  /// Takes what a fresh scan found, keeping everything you set yourself.
  void absorb(Game s) {
    name = s.name;
    exe = s.exe ?? exe;
    args = s.args ?? args;
    workingDir = s.workingDir ?? workingDir;
    installDir = s.installDir ?? installDir;
    launchUri = s.launchUri ?? launchUri;
    steamAppId = s.steamAppId ?? steamAppId;
    // Local Steam art beats anything found online.
    // A phone game only brings its icon, which never beats a real cover.
    if (source != GameSource.android || cover == null) cover = s.cover ?? cover;
    hero = s.hero ?? hero;
    logo = s.logo ?? logo;
    header = s.header ?? header;
    installed = true;
    if (s.platformMinutes > platformMinutes) platformMinutes = s.platformMinutes;
    if (s.lastPlayed != null && (lastPlayed == null || s.lastPlayed!.isAfter(lastPlayed!))) lastPlayed = s.lastPlayed;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'source': source.name,
        'name': name,
        if (exe != null) 'exe': exe,
        if (args != null) 'args': args,
        if (workingDir != null) 'workingDir': workingDir,
        if (installDir != null) 'installDir': installDir,
        if (launchUri != null) 'launchUri': launchUri,
        if (steamAppId != null) 'steamAppId': steamAppId,
        if (cover != null) 'cover': cover,
        if (hero != null) 'hero': hero,
        if (logo != null) 'logo': logo,
        if (header != null) 'header': header,
        if (summary != null) 'summary': summary,
        if (developer != null) 'developer': developer,
        if (genres.isNotEmpty) 'genres': genres,
        if (released != null) 'released': released,
        if (artChecked) 'artChecked': true,
        'installed': installed,
        if (hidden) 'hidden': true,
        if (playMinutes > 0) 'playMinutes': playMinutes,
        if (platformMinutes > 0) 'platformMinutes': platformMinutes,
        if (lastPlayed != null) 'lastPlayed': lastPlayed!.toIso8601String(),
        'addedAt': addedAt.toIso8601String(),
        if (status != null) 'status': status!.name,
        if (score != null) 'score': score,
        if (startedAt != null) 'startedAt': startedAt!.toIso8601String(),
        if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
        if (notes.isNotEmpty) 'notes': notes,
        if (myName != null) 'myName': myName,
        if (myCover != null) 'myCover': myCover,
        if (myHero != null) 'myHero': myHero,
        if (myLogo != null) 'myLogo': myLogo,
        if (heroY != -1) 'heroY': heroY,
        if (dim != 0) 'dim': dim,
        if (accent != null) 'accent': accent,
        if (textTitle) 'textTitle': true,
        if (source == GameSource.pc) 'pc': pcSettings.toJson(),
      };

  static DateTime? _d(Object? v) => v is String ? DateTime.tryParse(v) : null;

  factory Game.fromJson(Map<String, dynamic> j) => Game(
        id: j['id'] as String,
        source: GameSource.values.where((s) => s.name == j['source']).firstOrNull ?? GameSource.manual,
        name: j['name'] as String? ?? 'Game',
        exe: j['exe'] as String?,
        args: j['args'] as String?,
        workingDir: j['workingDir'] as String?,
        installDir: j['installDir'] as String?,
        launchUri: j['launchUri'] as String?,
        steamAppId: (j['steamAppId'] as num?)?.toInt(),
        cover: j['cover'] as String?,
        hero: j['hero'] as String?,
        logo: j['logo'] as String?,
        header: j['header'] as String?,
        summary: j['summary'] as String?,
        developer: j['developer'] as String?,
        genres: List<String>.from(j['genres'] ?? const []),
        released: j['released'] as String?,
        artChecked: j['artChecked'] == true,
        installed: j['installed'] != false,
        hidden: j['hidden'] == true,
        playMinutes: (j['playMinutes'] as num?)?.toInt() ?? 0,
        platformMinutes: (j['platformMinutes'] as num?)?.toInt() ?? 0,
        lastPlayed: _d(j['lastPlayed']),
        addedAt: _d(j['addedAt']),
        status: GameStatus.byName(j['status'] as String?),
        score: (j['score'] as num?)?.toInt(),
        startedAt: _d(j['startedAt']),
        finishedAt: _d(j['finishedAt']),
        notes: j['notes'] as String? ?? '',
        myName: j['myName'] as String?,
        myCover: j['myCover'] as String?,
        myHero: j['myHero'] as String?,
        myLogo: j['myLogo'] as String?,
        heroY: (j['heroY'] as num?)?.toDouble() ?? -1,
        dim: (j['dim'] as num?)?.toDouble() ?? 0,
        accent: (j['accent'] as num?)?.toInt(),
        textTitle: j['textTitle'] == true,
        pcSettings: j['pc'] is Map ? PcSettings.fromJson(Map<String, dynamic>.from(j['pc'] as Map)) : null,
      );
}

/// Valve's KeyValues text format (libraryfolders.vdf, appmanifest_*.acf, localconfig.vdf).
/// Returns nested maps of strings; keys keep their case.
Map<String, dynamic> parseVdf(String s) {
  var i = 0;
  String? token() {
    while (i < s.length) {
      final c = s[i];
      if (c == '/' && i + 1 < s.length && s[i + 1] == '/') {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
      } else if (c.trim().isEmpty) {
        i++;
      } else {
        break;
      }
    }
    if (i >= s.length) return null;
    final c = s[i];
    if (c == '{' || c == '}') {
      i++;
      return c;
    }
    if (c == '"') {
      i++;
      final b = StringBuffer();
      while (i < s.length && s[i] != '"') {
        if (s[i] == '\\' && i + 1 < s.length) {
          i++;
          b.write(switch (s[i]) { 'n' => '\n', 't' => '\t', _ => s[i] });
        } else {
          b.write(s[i]);
        }
        i++;
      }
      i++;
      return b.toString();
    }
    final start = i;
    while (i < s.length && s[i].trim().isNotEmpty && s[i] != '{' && s[i] != '}') {
      i++;
    }
    return s.substring(start, i);
  }

  Map<String, dynamic> block() {
    final m = <String, dynamic>{};
    while (true) {
      final k = token();
      if (k == null || k == '}') return m;
      final v = token();
      if (v == null) return m;
      m[k] = v == '{' ? block() : v;
    }
  }

  return block();
}

/// Case-insensitive walk down nested VDF maps.
dynamic vdfPath(dynamic m, List<String> keys) {
  var cur = m;
  for (final k in keys) {
    if (cur is! Map) return null;
    final lk = k.toLowerCase();
    cur = cur.entries.where((e) => (e.key as String).toLowerCase() == lk).firstOrNull?.value;
  }
  return cur;
}

/// Lower-case letters and digits only, for matching names across stores.
String normalizeGameName(String s) => s.toLowerCase().replaceAll(RegExp(r'[™®©]'), '').replaceAll(RegExp(r'[^a-z0-9]+'), '');

/// Steam tools and runtimes that show up as installed apps but aren't games.
bool isSteamTool(int appId, String name) {
  const ids = {228980, 1070560, 1391110, 1628350, 1493710, 961940, 1054830, 1113280, 1245040, 1420170, 1580130, 1887720, 2180100, 2348590, 2805730};
  if (ids.contains(appId)) return true;
  final n = name.toLowerCase();
  return n.contains('redistributable') || n.contains('steamworks') || n.startsWith('proton') || n.contains('steam linux runtime') || n.contains('dedicated server');
}

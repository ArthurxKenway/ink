import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../core/models.dart' show InkException;
import '../core/store.dart';
import '../platform/android_native.dart';
import '../platform/platform.dart';
import 'game.dart';
import 'pc/pc_engine.dart';
import 'pc/pc_files.dart' show fileExists;
import 'scan.dart';

export 'game.dart';

/// Your games: found on this PC, added by hand, with playtime and your list.
class Games extends ChangeNotifier {
  Games(this._store, this._http);
  final Store _store;
  final InkHttpClient _http;
  final Map<String, Game> _games = {};

  /// Runs Windows games on Android.
  final PcEngine pc = PcEngine();

  /// A PC game that stopped before you could play it, until its page has told you.
  Game? pcTrouble;

  bool scanning = false;
  DateTime? lastScan;

  /// The game Ink started and is timing, if any.
  Game? running;
  Timer? _poll;

  bool get supported => gamesSupported;

  Future<void> load() async {
    final j = await _store.readJson('games');
    if (j is List) {
      for (final g in j) {
        try {
          final game = Game.fromJson(Map<String, dynamic>.from(g as Map));
          _games[game.id] = game;
        } catch (_) {}
      }
    }
    if (supported) unawaited(scan());
    if (onAndroid) {
      unawaited(pc.refresh().catchError((Object _) {}));
      unawaited(_checkPc());
      _pcBack = AppLifecycleListener(onResume: _checkPc);
    }
  }

  void _save() {
    _store.writeLater('games', () => _games.values.map((g) => g.toJson()).toList());
    notifyListeners();
  }

  Game? operator [](String id) => _games[id];

  /// Visible games, most recently played first, then by name.
  List<Game> all({GameStatus? status, bool includeHidden = false}) {
    final l = _games.values.where((g) => (includeHidden || !g.hidden) && (status == null || g.listStatus == status)).toList();
    l.sort((a, b) {
      final la = a.lastPlayed, lb = b.lastPlayed;
      if (la != null || lb != null) {
        if (la == null) return 1;
        if (lb == null) return -1;
        final c = lb.compareTo(la);
        if (c != 0) return c;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return l;
  }

  List<Game> get hiddenGames => _games.values.where((g) => g.hidden).toList();

  /// Looks for installed games and merges them in. Games that are gone stay on
  /// your list, marked as not installed.
  Future<int> scan() async {
    if (scanning || !supported) return 0;
    scanning = true;
    notifyListeners();
    var added = 0;
    try {
      final found = await scanInstalled();
      final ids = found.map((g) => g.id).toSet();
      for (final g in found) {
        final have = _games[g.id];
        if (have == null) {
          _games[g.id] = g;
          added++;
        } else {
          have.absorb(g);
        }
      }
      for (final g in _games.values) {
        if (g.source == GameSource.pc) {
          g.installed = fileExists(g.exe);
        } else if (g.source != GameSource.manual && !ids.contains(g.id)) {
          g.installed = false;
        }
      }
      lastScan = DateTime.now();
      _save();
    } finally {
      scanning = false;
      notifyListeners();
    }
    unawaited(_fetchDetails());
    return added;
  }

  void add(Game g) {
    final have = _games[g.id];
    if (have != null) {
      have.hidden = false;
    } else {
      _games[g.id] = g;
    }
    _save();
    unawaited(_fetchDetails());
  }

  void edit(Game g, void Function(Game g) fn) {
    final before = g.status;
    fn(g);
    if (g.score != null) g.score = g.score!.clamp(1, 10);
    if (g.status != before) {
      final now = DateTime.now();
      if (g.status == GameStatus.playing) g.startedAt ??= now;
      if (g.status == GameStatus.completed) {
        g.startedAt ??= now;
        g.finishedAt ??= now;
      }
    }
    _save();
  }

  void remove(Game g) {
    if (g.addedByYou) {
      _games.remove(g.id);
    } else {
      // Scanned games would come back on the next scan, so hide them instead.
      g.hidden = true;
    }
    _save();
  }

  // ------------------------------------------------------------- playing

  /// Starts a game and times it while a program from its folder is running.
  Future<void> play(Game g) async {
    if (g.source == GameSource.pc) {
      if (!onAndroid) throw InkException('That game is on your phone.');
      pcTrouble = null;
      await pc.play(g);
    } else {
      await launchGame(g);
    }
    g.lastPlayed = DateTime.now();
    if (g.status == null || g.status == GameStatus.backlog || g.status == GameStatus.wishlist) {
      g.status = GameStatus.playing;
      g.startedAt ??= DateTime.now();
    }
    _save();
    _watch(g);
  }

  AppLifecycleListener? _away;

  /// Android doesn't let Ink see what other apps are doing, so a game counts as played
  /// from when Ink goes to the background until you come back (up to four hours).
  void _watchAway(Game g) {
    _away?.dispose();
    running = g;
    notifyListeners();
    DateTime? left;
    _away = AppLifecycleListener(
      onPause: () => left ??= DateTime.now(),
      onResume: () {
        final from = left;
        if (from == null) return;
        _away?.dispose();
        _away = null;
        running = null;
        g.playMinutes += DateTime.now().difference(from).inMinutes.clamp(0, 240);
        g.lastPlayed = DateTime.now();
        _save();
      },
    );
  }

  AppLifecycleListener? _pcBack;
  final Map<String, Completer<void>> _pcClosing = {};

  /// Completes when the PC program started as [id] has closed and you're back in Ink.
  Future<void> pcClosed(String id) => (_pcClosing[id] ??= Completer<void>()).future;

  /// Back in Ink: is the PC game still open, and if not, how long was it played?
  Future<void> _checkPc() async {
    try {
      final now = await pc.check();
      final last = now.last;
      if (last != null) {
        final g = _games[last.id];
        if (g != null) {
          g.playMinutes += (last.seconds / 60).round();
          if (pcFailed(last)) pcTrouble = g;
          _save();
        }
      }
      if (now.running != null) {
        running = _games[now.running];
      } else if (running?.source == GameSource.pc) {
        running = null;
      }
      if (last != null) _pcClosing.remove(last.id)?.complete();
      notifyListeners();
    } catch (_) {
      // No engine on this device.
    }
  }

  /// Closes the PC game that's open.
  Future<void> stopPc() async {
    await pc.stop();
    await _checkPc();
  }

  void _watch(Game g) {
    if (g.source == GameSource.pc) {
      // The game's screen keeps its own time; [_checkPc] collects it.
      running = g;
      return notifyListeners();
    }
    if (onAndroid) return _watchAway(g);
    _poll?.cancel();
    running = g;
    notifyListeners();
    final started = DateTime.now();
    var seen = false;
    var last = DateTime.now();
    _poll = Timer.periodic(const Duration(seconds: 20), (t) async {
      final now = DateTime.now();
      final on = await gameRunning(g);
      if (on) {
        seen = true;
        final whole = now.difference(last).inMinutes;
        if (whole > 0) {
          g.playMinutes += whole;
          last = last.add(Duration(minutes: whole));
        }
        g.lastPlayed = now;
        _save();
      } else if (seen || now.difference(started) > const Duration(minutes: 3)) {
        t.cancel();
        running = null;
        await _refreshSteam(g);
        notifyListeners();
      } else {
        last = now;
      }
    });
  }

  Future<void> _refreshSteam(Game g) async {
    final id = g.steamAppId;
    if (g.source != GameSource.steam || id == null) return;
    final pt = (await steamPlaytime())[id];
    if (pt != null && pt.$1 > g.platformMinutes) {
      g.platformMinutes = pt.$1;
      _save();
    }
  }

  // ------------------------------------------------------------- art & details

  bool _fetching = false;

  /// Fills in descriptions, genres and pictures from the Steam store, one game at a time.
  Future<void> _fetchDetails() async {
    if (_fetching) return;
    _fetching = true;
    try {
      for (final g in _games.values.where((g) => !g.artChecked).toList()) {
        try {
          await _details(g);
        } catch (e) {
          debugPrint('Games: details for ${g.name}: $e');
        }
        g.artChecked = true;
        _save();
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    } finally {
      _fetching = false;
    }
  }

  static const _cdn = 'https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps';

  Future<void> _details(Game g) async {
    var id = g.steamAppId;
    if (id == null) {
      final r = await _http.get('https://store.steampowered.com/api/storesearch/?term=${Uri.encodeQueryComponent(g.name)}&cc=US&l=english');
      if (!r.ok) return;
      final items = List<Map<String, dynamic>>.from((r.json() as Map)['items'] ?? const []);
      final want = normalizeGameName(g.name);
      // Phone games often share a word with an unrelated PC game: only the same name counts.
      final phone = g.source == GameSource.android;
      final hit = items.where((i) => normalizeGameName('${i['name']}') == want).firstOrNull ??
          (phone ? const <Map<String, dynamic>>[] : items).where((i) => normalizeGameName('${i['name']}').startsWith(want) || want.startsWith(normalizeGameName('${i['name']}'))).firstOrNull;
      id = (hit?['id'] as num?)?.toInt();
      if (id == null) return;
      g.steamAppId = id;
    }
    final r = await _http.get('https://store.steampowered.com/api/appdetails?appids=$id&l=english');
    if (!r.ok) return;
    final d = ((r.json() as Map)['$id'] as Map?)?['data'] as Map?;
    if (d == null) return;
    g.summary ??= _plain(d['short_description'] as String?);
    g.developer ??= (d['developers'] as List?)?.cast<String>().join(', ');
    if (g.genres.isEmpty) g.genres = [for (final x in (d['genres'] as List? ?? const [])) '${(x as Map)['description']}'];
    g.released ??= (d['release_date'] as Map?)?['date'] as String?;
    g.header ??= d['header_image'] as String?;
    g.hero ??= d['background_raw'] as String? ?? '$_cdn/$id/library_hero.jpg';
    if (g.source == GameSource.android) g.cover = null; // its icon, until now
    g.cover ??= '$_cdn/$id/library_600x900_2x.jpg';
    g.logo ??= '$_cdn/$id/logo.png';
  }

  static String? _plain(String? s) => s?.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#39;', "'").trim();

  // ------------------------------------------------------------- backup

  List<Map<String, dynamic>> exportJson() => _games.values.map((g) => g.toJson()).toList();

  /// Merges games from a backup: your list fields win, install details stay as scanned.
  int importJson(List<dynamic> l) {
    var n = 0;
    for (final x in l) {
      try {
        final g = Game.fromJson(Map<String, dynamic>.from(x as Map));
        final have = _games[g.id];
        if (have == null) {
          g.installed = g.source == GameSource.manual;
          _games[g.id] = g;
        } else {
          have
            ..status = g.status ?? have.status
            ..score = g.score ?? have.score
            ..startedAt = g.startedAt ?? have.startedAt
            ..finishedAt = g.finishedAt ?? have.finishedAt
            ..notes = g.notes.isNotEmpty ? g.notes : have.notes
            ..hidden = g.hidden
            ..myName = g.myName ?? have.myName
            ..myCover = g.myCover ?? have.myCover
            ..myHero = g.myHero ?? have.myHero
            ..myLogo = g.myLogo ?? have.myLogo
            ..heroY = g.customized ? g.heroY : have.heroY
            ..dim = g.customized ? g.dim : have.dim
            ..accent = g.accent ?? have.accent
            ..textTitle = g.customized ? g.textTitle : have.textTitle
            ..playMinutes = g.playMinutes > have.playMinutes ? g.playMinutes : have.playMinutes;
        }
        n++;
      } catch (_) {}
    }
    _save();
    return n;
  }

  @override
  void dispose() {
    _poll?.cancel();
    _away?.dispose();
    _pcBack?.dispose();
    pc.dispose();
    super.dispose();
  }
}

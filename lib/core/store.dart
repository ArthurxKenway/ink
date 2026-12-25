import '../downloads/site_rules.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../platform/platform.dart';
import 'models.dart';

/// JSON document persistence with debounced writes.
class Store {
  Store(this.kv);
  final KvBackend kv;
  final Map<String, Timer> _pending = {};
  final Map<String, String Function()> _writers = {};

  Future<dynamic> readJson(String name) async {
    final s = await kv.read(name);
    if (s == null || s.isEmpty) return null;
    try {
      return jsonDecode(s);
    } catch (e) {
      debugPrint('Store: $name is corrupt ($e); ignoring');
      return null;
    }
  }

  /// Schedule a write; repeated calls within [delay] collapse into one.
  void writeLater(String name, Object? Function() data, {Duration delay = const Duration(milliseconds: 400)}) {
    _writers[name] = () => jsonEncode(data());
    _pending[name]?.cancel();
    _pending[name] = Timer(delay, () => _flushOne(name));
  }

  Future<void> writeNow(String name, Object? data) => kv.write(name, jsonEncode(data));

  Future<void> _flushOne(String name) async {
    _pending.remove(name)?.cancel();
    final w = _writers.remove(name);
    if (w != null) await kv.write(name, w());
  }

  Future<void> flush() async {
    for (final n in _pending.keys.toList()) {
      await _flushOne(n);
    }
  }
}

enum ReaderTheme {
  ink('Ink', Color0.inkBg, Color0.inkFg),
  paper('Paper', Color0.paperBg, Color0.paperFg),
  sepia('Sepia', Color0.sepiaBg, Color0.sepiaFg),
  slate('Slate', Color0.slateBg, Color0.slateFg);

  const ReaderTheme(this.label, this.bg, this.fg);
  final String label;
  final int bg;
  final int fg;
}

/// Raw ARGB values so this file stays free of Flutter painting imports.
class Color0 {
  static const inkBg = 0xFF100E0C, inkFg = 0xFFDDD4C2;
  static const paperBg = 0xFFF1EADB, paperFg = 0xFF221D17;
  static const sepiaBg = 0xFFEADBC0, sepiaFg = 0xFF3B2F22;
  static const slateBg = 0xFF1C2127, slateFg = 0xFFC9D1D9;
}

class ReaderPrefs {
  ReaderPrefs({
    this.fontSize = 19,
    this.lineHeight = 1.7,
    this.width = 680,
    this.theme = ReaderTheme.ink,
    this.serif = true,
    this.justify = false,
  });

  double fontSize;
  double lineHeight;
  double width;
  ReaderTheme theme;
  bool serif;
  bool justify;

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'width': width,
        'theme': theme.name,
        'serif': serif,
        'justify': justify,
      };

  factory ReaderPrefs.fromJson(Map<String, dynamic> j) => ReaderPrefs(
        fontSize: (j['fontSize'] as num?)?.toDouble() ?? 19,
        lineHeight: (j['lineHeight'] as num?)?.toDouble() ?? 1.7,
        width: (j['width'] as num?)?.toDouble() ?? 680,
        theme: ReaderTheme.values.asNameMap()[j['theme']] ?? ReaderTheme.ink,
        serif: j['serif'] ?? true,
        justify: j['justify'] ?? false,
      );
}

const kDefaultLnRepo =
    'https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json';

class Settings extends ChangeNotifier {
  Settings(this._store);
  final Store _store;

  /// The id of the chosen look (see InkLooks).
  String look = 'ink';
  ReaderPrefs reader = ReaderPrefs();
  List<String> lnRepos = [kDefaultLnRepo];
  List<String> aniRepos = [];

  /// Mihon / Tachiyomi manga extension repositories (index.min.json).
  List<String> mangaRepos = [];

  /// IReader novel extension repositories (index.min.json), run by ink-bridge next to LNReader plugins.
  List<String> ireaderRepos = [];

  /// Shosetsu novel extension repositories (index.json), whose Lua scripts ink-bridge runs.
  List<String> shosetsuRepos = [];

  /// Cloudstream plugin repositories (repo.json or plugins.json), run by the ink-cloudstream add-on of ink-bridge.
  List<String> cloudstreamRepos = [];

  List<String> reposFor(MediaKind k) => switch (k) { MediaKind.novel => lnRepos, MediaKind.anime => aniRepos, MediaKind.manga => mangaRepos };
  bool showNsfw = false;
  Set<String> languages = {'English'};
  String? javaPath;
  String? bridgeJarPath;
  /// Start ink-bridge when Ink opens; otherwise it starts the first time an anime source needs it.
  bool autoStartBridge = false;

  /// Start the built-in torrent streaming engine with Ink, when it's bundled.
  bool streamEngine = true;

  /// You've read the one-time note about how torrent streams work.
  bool torrentNoticeSeen = false;

  /// Where downloads go; null means Downloads/Ink in your home folder.
  String? downloadDir;

  /// Referer and User-Agent to send per site when downloading.
  List<SiteRule> siteRules = [];

  /// Ink made the `magnet:` key itself (so it removes it again when you turn this off).
  bool createdMagnetKey = false;

  /// The Browser tab's bookmarks: `{title, url}`.
  List<({String title, String url})> bookmarks = [];

  /// Ad blocking in the Web tab.
  bool adBlock = true;

  /// Block lists you added (hosts files or domain lists), and single domains.
  List<String> adBlockLists = [];

  /// The well-known public lists Ink offers (on by default), and the adult-sites list (off).
  bool adBlockRecommended = true, adBlockAdult = false;
  Set<String> adBlockDomains = {};

  /// 'system', or a DNS-over-HTTPS provider: 'cloudflare' | 'google'.
  String dns = 'system';

  /// Send the start of each bridge connection in small pieces (gets past site-name filtering).
  bool splitTls = false;

  /// The painted page wipe between screens.
  bool motion = true;

  /// Dust drifting in the lamplight. Off by default: it keeps the window drawing
  /// all the time, and on some Windows GPUs that has crashed the Flutter engine.
  bool dust = false;

  /// Save a copy of your list automatically once a day.
  bool autoBackup = true;

  /// How many automatic backups to keep.
  int backupKeep = 10;

  /// What Ink calls you (set on the welcome screens).
  String? userName;

  /// The welcome screens are done. A new install starts without; an install
  /// from before they existed counts as done.
  bool onboarded = false;

  /// Download new versions of Ink by themselves and install them when Ink closes.
  bool autoUpdate = true;

  /// Show the song that's playing on your Discord profile (computers only). Off until
  /// you choose it: other people see it.
  bool discordMusic = false;

  /// The subtitles you keep a source to (source id: language; see sources/subtitled.dart).
  Map<String, String> sourceSubtitles = {};

  /// The last version whose patch notes were shown (see whats_new.dart).
  String? whatsNewSeen;

  /// The manga reader's layout (MangaMode name) and its long strip's width.
  String mangaMode = 'strip';
  double mangaWidth = 900;

  Future<void> load() async {
    final j = await _store.readJson('settings');
    if (j is! Map) return;
    look = j['look'] as String? ?? (j['themeMode'] == 'paper' ? 'paper' : look);
    if (j['reader'] is Map) reader = ReaderPrefs.fromJson(Map<String, dynamic>.from(j['reader']));
    lnRepos = List<String>.from(j['lnRepos'] ?? lnRepos);
    aniRepos = List<String>.from(j['aniRepos'] ?? aniRepos);
    mangaRepos = List<String>.from(j['mangaRepos'] ?? mangaRepos);
    ireaderRepos = List<String>.from(j['ireaderRepos'] ?? ireaderRepos);
    cloudstreamRepos = List<String>.from(j['cloudstreamRepos'] ?? cloudstreamRepos);
    shosetsuRepos = List<String>.from(j['shosetsuRepos'] ?? shosetsuRepos);
    showNsfw = j['showNsfw'] ?? false;
    languages = Set<String>.from(j['languages'] ?? languages);
    javaPath = j['javaPath'];
    bridgeJarPath = j['bridgeJarPath'];
    // A new key: the old one was on for everyone, from when the bridge only started this way.
    autoStartBridge = j['bridgeAtLaunch'] ?? false;
    streamEngine = j['streamEngine'] ?? true;
    torrentNoticeSeen = j['torrentNoticeSeen'] ?? false;
    downloadDir = j['downloadDir'] as String?;
    siteRules = [
      for (final r in (j['siteRules'] as List? ?? const []))
        if (r is Map) SiteRule.fromJson(Map<String, dynamic>.from(r)),
    ];
    createdMagnetKey = j['createdMagnetKey'] ?? false;
    adBlock = j['adBlock'] ?? true;
    adBlockRecommended = j['adBlockRecommended'] ?? true;
    adBlockAdult = j['adBlockAdult'] ?? false;
    adBlockLists = [for (final t in (j['adBlockLists'] as List? ?? const [])) if (t is String) t];
    adBlockDomains = {for (final t in (j['adBlockDomains'] as List? ?? const [])) if (t is String) t};
    bookmarks = [
      for (final b in (j['bookmarks'] as List? ?? const []))
        if (b is Map && b['url'] is String) (title: (b['title'] as String?) ?? b['url'] as String, url: b['url'] as String),
    ];
    dns = j['dns'] ?? 'system';
    splitTls = j['splitTls'] ?? false;
    motion = j['motion'] ?? true;
    dust = j['dust'] ?? false;
    autoBackup = j['autoBackup'] ?? true;
    backupKeep = (j['backupKeep'] as num?)?.toInt() ?? 10;
    userName = j['userName'] as String?;
    onboarded = j['onboarded'] ?? true;
    autoUpdate = j['autoUpdate'] ?? true;
    discordMusic = j['discordMusic'] ?? false;
    sourceSubtitles = {
      if (j['sourceSubtitles'] is Map)
        for (final e in (j['sourceSubtitles'] as Map).entries) '${e.key}': '${e.value}',
    };
    whatsNewSeen = j['whatsNewSeen'] as String?;
    mangaMode = j['mangaMode'] as String? ?? 'strip';
    mangaWidth = (j['mangaWidth'] as num?)?.toDouble() ?? 900;
  }

  void update(void Function(Settings s) fn) {
    fn(this);
    notifyListeners();
    _store.writeLater('settings', () => {
          'look': look,
          'reader': reader.toJson(),
          'lnRepos': lnRepos,
          'aniRepos': aniRepos,
          'mangaRepos': mangaRepos,
          'ireaderRepos': ireaderRepos,
          'cloudstreamRepos': cloudstreamRepos,
          'shosetsuRepos': shosetsuRepos,
          'showNsfw': showNsfw,
          'languages': languages.toList(),
          'javaPath': javaPath,
          'bridgeJarPath': bridgeJarPath,
          'bridgeAtLaunch': autoStartBridge,
          'streamEngine': streamEngine,
          'torrentNoticeSeen': torrentNoticeSeen,
          'downloadDir': downloadDir,
          'siteRules': [for (final r in siteRules) r.toJson()],
          'createdMagnetKey': createdMagnetKey,
          'adBlock': adBlock,
          'adBlockLists': adBlockLists,
          'adBlockRecommended': adBlockRecommended,
          'adBlockAdult': adBlockAdult,
          'adBlockDomains': adBlockDomains.toList(),
          'bookmarks': [for (final b in bookmarks) {'title': b.title, 'url': b.url}],
          'dns': dns,
          'splitTls': splitTls,
          'motion': motion,
          'autoBackup': autoBackup,
          'backupKeep': backupKeep,
          'dust': dust,
          'userName': userName,
          'onboarded': onboarded,
          'autoUpdate': autoUpdate,
          'discordMusic': discordMusic,
          'sourceSubtitles': sourceSubtitles,
          'whatsNewSeen': whatsNewSeen,
          'mangaMode': mangaMode,
          'mangaWidth': mangaWidth,
        });
  }
}

/// Saved copies of library items, for Undo.
class LibrarySnapshot {
  const LibrarySnapshot(this.items);
  final Map<String, Map<String, dynamic>> items;
  bool get isEmpty => items.isEmpty;
}

class Library extends ChangeNotifier {
  Library(this._store);
  final Store _store;
  final Map<String, LibraryItem> _items = {};

  Future<void> load() async {
    final j = await _store.readJson('library');
    if (j is! List) return;
    for (final raw in j) {
      try {
        final it = LibraryItem.fromJson(Map<String, dynamic>.from(raw));
        _items[it.entry.key] = it;
      } catch (e) {
        debugPrint('Library: skipped bad item ($e)');
      }
    }
  }

  void _save() {
    _notify();
    _store.writeLater('library', () => _items.values.map((e) => e.toJson()).toList());
  }

  /// Screens save progress while they are being torn down (the reader's dispose);
  /// telling listeners then would rebuild a locked tree, so wait for the frame to end.
  bool _notifyQueued = false;
  void _notify() {
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      notifyListeners();
      return;
    }
    if (_notifyQueued) return;
    _notifyQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyQueued = false;
      notifyListeners();
    });
  }

  LibraryItem? operator [](String key) => _items[key];

  List<LibraryItem> items(MediaKind kind) {
    final l = _items.values.where((i) => i.inLibrary && i.entry.kind == kind).toList();
    l.sort((a, b) => (b.lastOpenedAt ?? b.addedAt).compareTo(a.lastOpenedAt ?? a.addedAt));
    return l;
  }

  List<LibraryItem> history() {
    final l = _items.values.where((i) => i.lastOpenedAt != null).toList();
    l.sort((a, b) => b.lastOpenedAt!.compareTo(a.lastOpenedAt!));
    return l;
  }

  bool contains(Entry e) => _items[e.key]?.inLibrary ?? false;

  /// Every title in your list, any kind, newest activity first.
  List<LibraryItem> all({MediaKind? kind, ListStatus? status}) {
    final l = _items.values
        .where((i) => i.inLibrary && (kind == null || i.entry.kind == kind) && (status == null || i.listStatus == status))
        .toList();
    l.sort((a, b) => _activity(b).compareTo(_activity(a)));
    return l;
  }

  static DateTime _activity(LibraryItem i) => [i.lastOpenedAt, i.tracking.updatedAt, i.addedAt].whereType<DateTime>().reduce((a, b) => a.isAfter(b) ? a : b);

  /// A title imported from MyAnimeList has no source. When you add the same title from a
  /// real source, its record (status, score, dates, count) moves onto that one.
  void _adoptListOnly(Entry e) {
    if (_items[e.key]?.inLibrary ?? false) return;
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final want = norm(e.title);
    for (final o in _items.values.toList()) {
      if (!o.entry.isListOnly || o.entry.kind != e.kind || norm(o.entry.title) != want) continue;
      final it = track(e);
      it.tracking
        ..status = o.tracking.status
        ..score = o.tracking.score
        ..startedAt = o.tracking.startedAt
        ..finishedAt = o.tracking.finishedAt
        ..repeats = o.tracking.repeats
        ..notes = o.tracking.notes
        ..manualProgress = o.tracking.manualProgress
        ..totalUnits = o.tracking.totalUnits
        ..malId = o.tracking.malId;
      _items.remove(o.entry.key);
      return;
    }
  }

  /// Edits your record of a title. Picking a status puts it in your library.
  void editTracking(Entry e, void Function(Tracking t) edit) {
    if (!e.isListOnly) _adoptListOnly(e);
    final it = track(e);
    final before = it.tracking.status;
    edit(it.tracking);
    final t = it.tracking;
    if (t.status != null && t.status != before) {
      it.inLibrary = true;
      final now = DateTime.now();
      if ((t.status == ListStatus.current || t.status == ListStatus.repeating) && t.startedAt == null) t.startedAt = now;
      if (t.status == ListStatus.completed) {
        t.startedAt ??= now;
        t.finishedAt ??= now;
        final total = it.totalCount;
        if (total != null && it.doneCount < total) t.manualProgress = total;
        if (before == ListStatus.repeating) t.repeats++;
      }
    }
    if (t.score != null) t.score = t.score!.clamp(1, 10);
    t.updatedAt = DateTime.now();
    _cleanup(it);
    _save();
  }

  /// Opening or finishing units moves the list status along on its own.
  void _autoTrack(LibraryItem it) {
    final t = it.tracking;
    final now = DateTime.now();
    if (t.status == null || t.status == ListStatus.planned || t.status == ListStatus.paused) {
      if (it.doneCount > 0 || it.lastOpenedAt != null) {
        if (t.status != null) t.status = ListStatus.current;
        t.startedAt ??= now;
      }
    }
    final finished = it.units.isNotEmpty &&
        it.unreadCount == 0 &&
        const {EntryStatus.completed, EntryStatus.finished}.contains(it.entry.status);
    if (finished && t.status != ListStatus.completed && t.status != ListStatus.dropped) {
      if (t.status == ListStatus.repeating) t.repeats++;
      if (t.status != null) t.status = ListStatus.completed;
      t.finishedAt ??= now;
    }
  }

  /// Get or create the tracking record for an entry (not necessarily in the library).
  LibraryItem track(Entry e) => _items.putIfAbsent(e.key, () => LibraryItem(entry: e, inLibrary: false));

  void setInLibrary(Entry e, bool value, {List<Unit>? units}) {
    if (value && !e.isListOnly) _adoptListOnly(e);
    final it = track(e);
    it.entry.merge(e);
    it.inLibrary = value;
    if (!value) it.tracking.clear();
    if (units != null) it.units = units;
    _cleanup(it);
    _save();
  }

  void updateUnits(Entry e, List<Unit> units) {
    final it = _items[e.key];
    if (it == null) return;
    it.entry.merge(e);
    it.units = units;
    _save();
  }

  void markOpened(Entry e, Unit u, List<Unit> units) {
    final it = track(e);
    it.entry.merge(e);
    if (units.isNotEmpty) it.units = units;
    it.lastUnitPath = u.path;
    it.lastOpenedAt = DateTime.now();
    _autoTrack(it);
    _save();
  }

  void setProgress(Entry e, Unit u, {double? position, bool? read}) {
    final it = track(e);
    final p = it.progress.putIfAbsent(u.path, () => UnitProgress());
    if (position != null) p.position = position;
    if (read != null) p.read = read;
    p.updatedAt = DateTime.now();
    if (read == true) _autoTrack(it);
    _save();
  }

  void markRead(Entry e, Iterable<Unit> units, bool read) {
    final it = track(e);
    for (final u in units) {
      (it.progress[u.path] ??= UnitProgress()).read = read;
    }
    if (read) _autoTrack(it);
    _save();
  }

  void removeFromHistory(LibraryItem it) {
    it.lastOpenedAt = null;
    _cleanup(it);
    _save();
  }

  // ------------------------------------------------------------ bulk edits with undo
  //
  // Destructive actions take a snapshot first and hand it back, so the UI can offer
  // Undo instead of asking "are you sure?" every time.

  /// Copies of these items as they are now (JSON round-trip, so later edits don't leak in).
  LibrarySnapshot snapshot(Iterable<String> keys) => LibrarySnapshot({
        for (final k in keys)
          if (_items[k] != null) k: _items[k]!.toJson(),
      });

  /// Puts snapshotted items back exactly as they were.
  void restore(LibrarySnapshot s) {
    s.items.forEach((k, j) => _items[k] = LibraryItem.fromJson(jsonDecode(jsonEncode(j))));
    _save();
  }

  LibrarySnapshot removeMany(Iterable<String> keys) {
    final snap = snapshot(keys);
    for (final k in keys) {
      final it = _items[k];
      if (it == null) continue;
      it.inLibrary = false;
      it.tracking.clear();
      _cleanup(it);
    }
    _save();
    return snap;
  }

  void markReadMany(Iterable<String> keys, bool read) {
    for (final k in keys) {
      final it = _items[k];
      if (it == null) continue;
      for (final u in it.units) {
        final p = it.progress.putIfAbsent(u.path, () => UnitProgress());
        p.read = read;
        if (!read) p.position = 0;
      }
    }
    _save();
  }

  /// Forget every chapter/episode position and read mark for one title.
  LibrarySnapshot resetProgress(String key) {
    final snap = snapshot([key]);
    final it = _items[key];
    if (it != null) {
      it.progress.clear();
      it.lastUnitPath = null;
      _cleanup(it);
    }
    _save();
    return snap;
  }

  /// Empties History. Titles stay in the library with their progress.
  LibrarySnapshot clearHistory() {
    final keys = _items.values.where((i) => i.lastOpenedAt != null).map((i) => i.entry.key).toList();
    final snap = snapshot(keys);
    for (final k in keys) {
      final it = _items[k]!;
      it.lastOpenedAt = null;
      _cleanup(it);
    }
    _save();
    return snap;
  }

  /// Removes every read mark and position, everywhere.
  LibrarySnapshot resetAllProgress() {
    final snap = snapshot(_items.keys.toList());
    for (final it in _items.values.toList()) {
      it.progress.clear();
      it.lastUnitPath = null;
      _cleanup(it);
    }
    _save();
    return snap;
  }

  // ------------------------------------------------------------ backup

  Map<String, dynamic> exportJson() => {
        'app': 'ink',
        'format': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'library': _items.values.map((e) => e.toJson()).toList(),
      };

  /// Merges a backup: titles in the backup replace the same titles here; others are kept.
  /// Returns how many titles were imported.
  int importJson(Map<String, dynamic> j) {
    if (j['app'] != 'ink' || j['library'] is! List) {
      throw const FormatException('This isn’t an Ink backup file.');
    }
    var n = 0;
    for (final raw in j['library'] as List) {
      try {
        final it = LibraryItem.fromJson(Map<String, dynamic>.from(raw));
        _items[it.entry.key] = it;
        n++;
      } catch (_) {}
    }
    _save();
    return n;
  }

  // ------------------------------------------------------------ new chapters

  /// Titles whose last check found units that weren't there before. Key -> count.
  final Map<String, int> freshUnits = {};

  /// Merges a fresh unit list and remembers how many are new.
  int applyFetchedUnits(Entry e, List<Unit> units) {
    final it = _items[e.key];
    if (it == null) return 0;
    final before = it.units.map((u) => u.path).toSet();
    final added = before.isEmpty ? 0 : units.where((u) => !before.contains(u.path)).length;
    it.entry.merge(e);
    it.units = units;
    if (added > 0) freshUnits[e.key] = (freshUnits[e.key] ?? 0) + added;
    _save();
    return added;
  }

  void clearFresh(String key) {
    if (freshUnits.remove(key) != null) _notify();
  }

  void _cleanup(LibraryItem it) {
    if (!it.inLibrary && it.lastOpenedAt == null && it.progress.isEmpty && it.tracking.isEmpty) _items.remove(it.entry.key);
  }
}

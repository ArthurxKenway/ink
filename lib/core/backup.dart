import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../addons/stremio_addon_service.dart';
import '../feeds/feed_source_service.dart';
import '../games/games.dart';
import 'store.dart';

/// Backups of your list: saved by hand, and automatically once a day.
class Backups extends ChangeNotifier {
  Backups(this._store, this._library, this._settings, this._games, this._addons, this._feeds);
  final Store _store;
  final Library _library;
  final Settings _settings;
  final Games _games;
  final StremioAddonService _addons;
  final FeedSourceService _feeds;
  Timer? _timer;

  static const _prefix = 'backups';

  /// Everything worth keeping: titles, progress, list status and scores, repositories.
  Map<String, dynamic> build() => {
        ..._library.exportJson(),
        'games': _games.exportJson(),
        'addons': _addons.exportJson(),
        'feeds': _feeds.exportJson(),
        'repos': {'novel': _settings.lnRepos, 'anime': _settings.aniRepos, 'manga': _settings.mangaRepos, 'ireader': _settings.ireaderRepos, 'cloudstream': _settings.cloudstreamRepos, 'shosetsu': _settings.shosetsuRepos},
      };

  String encode() => const JsonEncoder.withIndent(' ').convert(build());

  /// Merges a backup in. Returns (titles, repositories added).
  (int, int) restore(Map<String, dynamic> j) {
    var n = _library.importJson(j);
    if (j['games'] is List) n += _games.importJson(j['games'] as List);
    return (n, restoreSources(j));
  }

  /// Merges only the sources in [j] (addons, feeds, repositories). Your library,
  /// progress and history are untouched. Returns how many repositories were added.
  int restoreSources(Map<String, dynamic> j) {
    if (j['addons'] is List) _addons.importJson(j['addons'] as List);
    if (j['feeds'] is List) _feeds.importJson(j['feeds'] as List);
    var added = 0;
    final repos = j['repos'];
    if (repos is Map) {
      _settings.update((s) {
        for (final (list, key) in [(s.lnRepos, 'novel'), (s.aniRepos, 'anime'), (s.mangaRepos, 'manga'), (s.ireaderRepos, 'ireader'), (s.cloudstreamRepos, 'cloudstream'), (s.shosetsuRepos, 'shosetsu')]) {
          for (final r in [for (final x in (repos[key] as List? ?? const [])) if (x is String && x.trim().isNotEmpty) x.trim()]) {
            if (!list.contains(r)) {
              list.add(r);
              added++;
            }
          }
        }
      });
    }
    return added;
  }

  static String stamp(DateTime t) =>
      '${t.year}-${_pad(t.month)}-${_pad(t.day)}_${_pad(t.hour)}${_pad(t.minute)}';
  static String _pad(int n) => n.toString().padLeft(2, '0');

  /// Saved automatic backups, newest first (names like `backups/ink-2026-12-09_1830`).
  Future<List<String>> list() async {
    final l = await _store.kv.list(_prefix);
    l.sort((a, b) => b.compareTo(a));
    return l;
  }

  Future<DateTime?> lastAuto() async {
    final l = await list();
    if (l.isEmpty) return null;
    final m = RegExp(r'(\d{4})-(\d\d)-(\d\d)_(\d\d)(\d\d)').firstMatch(l.first);
    if (m == null) return null;
    final g = [for (var i = 1; i <= 5; i++) int.parse(m[i]!)];
    return DateTime(g[0], g[1], g[2], g[3], g[4]);
  }

  /// Writes an automatic backup now and drops the oldest past the limit.
  Future<void> saveAuto() async {
    if (_library.all().isEmpty && _library.history().isEmpty && _games.all(includeHidden: true).isEmpty) return;
    await _store.writeNow('$_prefix/ink-${stamp(DateTime.now())}', build());
    final l = await list();
    for (final old in l.skip(_settings.backupKeep)) {
      await _store.kv.delete(old);
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>?> read(String name) async {
    final j = await _store.readJson(name);
    return j is Map ? Map<String, dynamic>.from(j) : null;
  }

  /// Folder the automatic backups are in, when there is one on disk.
  String? get folder {
    final base = _store.kv.location;
    return base == null ? null : '$base${base.contains('\\') ? '\\' : '/'}$_prefix';
  }

  /// Backs up at start if a day has passed, then checks every hour.
  void start() {
    Future<void> check() async {
      if (!_settings.autoBackup) return;
      try {
        final last = await lastAuto();
        if (last == null || DateTime.now().difference(last) > const Duration(hours: 24)) await saveAuto();
      } catch (e) {
        debugPrint('Backups: $e');
      }
    }

    unawaited(check());
    _timer = Timer.periodic(const Duration(hours: 1), (_) => check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

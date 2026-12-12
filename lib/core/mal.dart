import 'dart:convert';

import 'models.dart';
import 'store.dart';
import '../platform/platform.dart';

/// One row of a MyAnimeList XML export.
class MalRow {
  MalRow({
    required this.kind,
    required this.id,
    required this.title,
    this.type,
    this.total,
    this.done = 0,
    this.status,
    this.score,
    this.started,
    this.finished,
    this.repeats = 0,
    this.notes = '',
  });

  final MediaKind kind;
  final int id;
  final String title;
  final String? type;
  final int? total;
  final int done;
  final ListStatus? status;
  final int? score;
  final DateTime? started;
  final DateTime? finished;
  final int repeats;
  final String notes;
}

class MalImportResult {
  MalImportResult(this.added, this.updated, this.skippedManga);
  final int added;
  final int updated;

  /// Manga rows: Ink has no manga reader yet, so only light novels come in.
  final int skippedManga;
}

/// Reads and writes MyAnimeList's list export format (.xml or .xml.gz).
class Mal {
  /// Parses a MAL export. Anime rows always; manga rows only when they are novels.
  static (List<MalRow>, int) parse(String xml) {
    if (!xml.contains('<myanimelist')) throw const FormatException('This isn’t a MyAnimeList export file.');
    final rows = <MalRow>[];
    var skipped = 0;
    for (final m in RegExp(r'<(anime|manga)>(.*?)</\1>', dotAll: true).allMatches(xml)) {
      final anime = m[1] == 'anime';
      final body = m[2]!;
      String? f(String tag) {
        final r = RegExp('<$tag>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</$tag>', dotAll: true).firstMatch(body);
        final v = r?[1]?.trim();
        return v == null || v.isEmpty ? null : _unescape(v);
      }

      int? n(String tag) => int.tryParse(f(tag) ?? '');
      final type = f(anime ? 'series_type' : 'manga_type') ?? '';
      if (!anime && !type.toLowerCase().contains('novel')) {
        skipped++;
        continue;
      }
      final total = n(anime ? 'series_episodes' : 'manga_chapters');
      final score = n('my_score');
      rows.add(MalRow(
        kind: anime ? MediaKind.anime : MediaKind.novel,
        id: n(anime ? 'series_animedb_id' : 'manga_mangadb_id') ?? 0,
        title: f(anime ? 'series_title' : 'manga_title') ?? 'Untitled',
        type: type.isEmpty ? null : type,
        total: total == null || total == 0 ? null : total,
        done: n(anime ? 'my_watched_episodes' : 'my_read_chapters') ?? 0,
        status: (f(anime ? 'my_rewatching' : 'my_rereading') == '1') ? ListStatus.repeating : ListStatus.fromMal(f('my_status')),
        score: score == null || score == 0 ? null : score,
        started: _date(f('my_start_date')),
        finished: _date(f('my_finish_date')),
        repeats: n(anime ? 'my_times_watched' : 'my_times_read') ?? 0,
        notes: f('my_comments') ?? '',
      ));
    }
    return (rows, skipped);
  }

  /// Adds the rows to your list. A title already in Ink (same MAL id, or same name and
  /// kind) gets the MAL record; the rest become list-only titles you can link to a source later.
  static MalImportResult import(Library lib, String xml) {
    final (rows, skipped) = parse(xml);
    var added = 0, updated = 0;
    final existing = lib.all();
    for (final r in rows) {
      LibraryItem? match;
      for (final it in existing) {
        if (it.entry.kind != r.kind) continue;
        if ((r.id != 0 && it.tracking.malId == r.id) || normTitle(it.entry.title) == normTitle(r.title)) {
          match = it;
          break;
        }
      }
      final entry = match?.entry ??
          Entry(sourceId: listOnlySource, kind: r.kind, path: r.id != 0 ? 'mal/${r.id}' : 'title/${normTitle(r.title)}', title: r.title);
      match == null ? added++ : updated++;
      lib.editTracking(entry, (t) {
        t.status = r.status ?? t.status;
        t.score = r.score ?? t.score;
        t.startedAt = r.started ?? t.startedAt;
        t.finishedAt = r.finished ?? t.finishedAt;
        t.repeats = r.repeats > t.repeats ? r.repeats : t.repeats;
        if (r.notes.isNotEmpty) t.notes = r.notes;
        if (r.done > 0) t.manualProgress = r.done;
        t.totalUnits = r.total ?? t.totalUnits;
        if (r.id != 0) t.malId = r.id;
      });
      lib.setInLibrary(entry, true);
    }
    return MalImportResult(added, updated, skipped);
  }

  /// A MAL-format export of one kind (MAL takes anime and manga lists as separate files).
  /// Titles without a MAL id are left out by MAL's importer; [findIds] fills those in first.
  static String export(List<LibraryItem> items, MediaKind kind) {
    final anime = kind == MediaKind.anime;
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" ?>')
      ..writeln('<myanimelist>')
      ..writeln('  <myinfo><user_export_type>${anime ? 1 : 2}</user_export_type></myinfo>');
    for (final it in items.where((i) => i.entry.kind == kind)) {
      final t = it.tracking;
      final s = it.listStatus;
      String e(String tag, Object? v) => '    <$tag>${v ?? ''}</$tag>';
      String c(String tag, String v) => '    <$tag><![CDATA[${v.replaceAll(']]>', ']] >')}]]></$tag>';
      b.writeln(anime ? '  <anime>' : '  <manga>');
      b.writeln(e(anime ? 'series_animedb_id' : 'manga_mangadb_id', t.malId ?? 0));
      b.writeln(c(anime ? 'series_title' : 'manga_title', it.entry.title));
      b.writeln(e(anime ? 'series_episodes' : 'manga_chapters', it.totalCount ?? 0));
      b.writeln(e(anime ? 'my_watched_episodes' : 'my_read_chapters', it.doneCount));
      b.writeln(e('my_start_date', _fmt(t.startedAt)));
      b.writeln(e('my_finish_date', _fmt(t.finishedAt)));
      b.writeln(e('my_score', t.score ?? 0));
      b.writeln(e('my_status', s.mal(kind)));
      b.writeln(c('my_comments', t.notes));
      b.writeln(e(anime ? 'my_times_watched' : 'my_times_read', t.repeats));
      b.writeln(e(anime ? 'my_rewatching' : 'my_rereading', s == ListStatus.repeating ? 1 : 0));
      b.writeln(e('update_on_import', 1));
      b.writeln(anime ? '  </anime>' : '  </manga>');
    }
    b.writeln('</myanimelist>');
    return b.toString();
  }

  /// Looks up MAL ids by title on Jikan (a public MyAnimeList API), for titles that have none.
  /// Only a confident match (same title, ignoring case and punctuation) is kept. Returns how many were found.
  static Future<int> findIds(Library lib, InkHttpClient http, Iterable<LibraryItem> items,
      {void Function(int done, int total)? onProgress}) async {
    final todo = items.where((i) => i.tracking.malId == null).toList();
    var found = 0;
    for (var i = 0; i < todo.length; i++) {
      onProgress?.call(i, todo.length);
      final it = todo[i];
      final type = it.entry.kind == MediaKind.anime ? 'anime' : 'manga';
      try {
        final r = await http.get('https://api.jikan.moe/v4/$type?q=${Uri.encodeQueryComponent(it.entry.title)}&limit=5');
        if (r.status == 200) {
          final data = (jsonDecode(r.decode())['data'] as List?) ?? const [];
          final want = normTitle(it.entry.title);
          for (final d in data) {
            final titles = [d['title'], d['title_english'], for (final t in (d['titles'] as List? ?? const [])) t['title']]
                .whereType<String>()
                .map(normTitle);
            if (titles.contains(want)) {
              lib.editTracking(it.entry, (t) {
                t.malId = d['mal_id'] as int?;
                t.totalUnits ??= (d[type == 'anime' ? 'episodes' : 'chapters'] as num?)?.toInt();
              });
              found++;
              break;
            }
          }
        }
      } catch (_) {}
      // Jikan allows about three requests a second.
      await Future<void>.delayed(const Duration(milliseconds: 420));
    }
    onProgress?.call(todo.length, todo.length);
    return found;
  }

  static String normTitle(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static DateTime? _date(String? s) {
    if (s == null || s.startsWith('0000')) return null;
    final p = s.split('-').map((x) => int.tryParse(x) ?? 0).toList();
    if (p.length < 3 || p[0] == 0) return null;
    return DateTime(p[0], p[1] == 0 ? 1 : p[1], p[2] == 0 ? 1 : p[2]);
  }

  static String _fmt(DateTime? d) => d == null
      ? '0000-00-00'
      : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

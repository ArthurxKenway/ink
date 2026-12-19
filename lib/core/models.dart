/// Shared data model for both novel (LNReader) and anime (Aniyomi) content.
library;

enum MediaKind {
  novel,
  anime,
  manga;

  /// Read (novels, manga) rather than watched (anime).
  bool get reads => this != anime;

  String get unitName => reads ? 'Chapter' : 'Episode';
  String get unitsName => reads ? 'Chapters' : 'Episodes';
  String get label => switch (this) { novel => 'Novels', anime => 'Anime', manga => 'Manga' };

  /// For phrases like "novel sources".
  String get adjective => switch (this) { novel => 'novel', anime => 'anime', manga => 'manga' };
}

enum EntryStatus {
  unknown('Unknown'),
  ongoing('Ongoing'),
  completed('Completed'),
  licensed('Licensed'),
  finished('Publishing finished'),
  cancelled('Cancelled'),
  hiatus('On hiatus');

  const EntryStatus(this.label);
  final String label;

  /// LNReader uses strings.
  static EntryStatus fromLn(String? s) => switch (s) {
        'Ongoing' => ongoing,
        'Completed' => completed,
        'Licensed' => licensed,
        'Publishing Finished' => finished,
        'Cancelled' => cancelled,
        'On Hiatus' => hiatus,
        _ => unknown,
      };

  /// Aniyomi uses SAnime.status ints.
  static EntryStatus fromAniyomi(int? s) => switch (s) {
        1 => ongoing,
        2 => completed,
        3 => licensed,
        4 => finished,
        5 => cancelled,
        6 => hiatus,
        _ => unknown,
      };
}

/// A content source (one LNReader plugin, or one source inside an Aniyomi extension).
class SourceRef {
  const SourceRef({
    required this.id,
    required this.name,
    required this.kind,
    required this.lang,
    this.iconUrl,
    this.site,
    this.extensionId,
    this.supportsLatest = true,
    this.nsfw = false,
  });

  /// Globally unique: `ln:<pluginId>` or `ani:<sourceId>`.
  final String id;
  final String name;
  final MediaKind kind;
  final String lang;
  final String? iconUrl;
  final String? site;
  final String? extensionId;
  final bool supportsLatest;
  final bool nsfw;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'lang': lang,
        'iconUrl': iconUrl,
        'site': site,
        'extensionId': extensionId,
        'supportsLatest': supportsLatest,
        'nsfw': nsfw,
      };

  factory SourceRef.fromJson(Map<String, dynamic> j) => SourceRef(
        id: j['id'],
        name: j['name'],
        kind: MediaKind.values.byName(j['kind']),
        lang: j['lang'] ?? '',
        iconUrl: j['iconUrl'],
        site: j['site'],
        extensionId: j['extensionId'],
        supportsLatest: j['supportsLatest'] ?? true,
        nsfw: j['nsfw'] ?? false,
      );
}

/// Collapses whitespace and trims separators that sources leave behind,
/// e.g. a line break, spaces and a stray comma between two author names.
String tidyText(String s) => s
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAllMapped(RegExp(r'\s+([,;])'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'([,;])(?=\S)'), (m) => '${m[1]} ')
    .replaceAll(RegExp(r'^[\s,;·|-]+|[\s,;·|-]+$'), '')
    .trim();

/// Source id for titles that are on your list but not linked to any source yet
/// (imported from MyAnimeList, or added by hand).
const listOnlySource = 'list';

/// Source id for movies and shows from your Stremio addons (path is `type/id`).
const addonSource = 'stremio';

/// A novel or an anime series.
class Entry {
  Entry({
    required this.sourceId,
    required this.kind,
    required this.path,
    required this.title,
    this.cover,
    this.author,
    this.artist,
    this.summary,
    this.genres = const [],
    this.status = EntryStatus.unknown,
    this.coverHeaders = const {},
    this.extra = const {},
  });

  final String sourceId;
  final MediaKind kind;

  /// Source-relative path (LNReader) or url (Aniyomi), as the source returned it.
  final String path;
  String title;
  String? cover;
  String? author;
  String? artist;
  String? summary;
  List<String> genres;
  EntryStatus status;
  Map<String, String> coverHeaders;

  /// Raw fields the source needs back verbatim (Aniyomi SAnime fields).
  Map<String, dynamic> extra;

  String get key => '$sourceId|$path';

  bool get isListOnly => sourceId == listOnlySource;

  /// A movie or show from your Stremio addons, shown under Movies & TV.
  bool get isAddon => sourceId == addonSource;

  Entry merge(Entry d) {
    title = d.title.isNotEmpty ? d.title : title;
    cover = d.cover ?? cover;
    author = d.author ?? author;
    artist = d.artist ?? artist;
    summary = d.summary ?? summary;
    genres = d.genres.isNotEmpty ? d.genres : genres;
    status = d.status != EntryStatus.unknown ? d.status : status;
    if (d.coverHeaders.isNotEmpty) coverHeaders = d.coverHeaders;
    if (d.extra.isNotEmpty) extra = d.extra;
    return this;
  }

  Map<String, dynamic> toJson() => {
        'sourceId': sourceId,
        'kind': kind.name,
        'path': path,
        'title': title,
        'cover': cover,
        'author': author,
        'artist': artist,
        'summary': summary,
        'genres': genres,
        'status': status.name,
        'coverHeaders': coverHeaders,
        'extra': extra,
      };

  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
        sourceId: j['sourceId'],
        kind: MediaKind.values.byName(j['kind']),
        path: j['path'],
        title: j['title'] ?? '',
        cover: j['cover'],
        author: j['author'],
        artist: j['artist'],
        summary: j['summary'],
        genres: List<String>.from(j['genres'] ?? const []),
        status: EntryStatus.values.asNameMap()[j['status']] ?? EntryStatus.unknown,
        coverHeaders: Map<String, String>.from(j['coverHeaders'] ?? const {}),
        extra: Map<String, dynamic>.from(j['extra'] ?? const {}),
      );
}

/// A chapter (novel) or episode (anime).
class Unit {
  Unit({
    required this.path,
    required this.name,
    this.number,
    this.date,
    this.scanlator,
    this.extra = const {},
  });

  final String path;
  final String name;
  final double? number;
  final String? date;
  final String? scanlator;
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'number': number,
        'date': date,
        'scanlator': scanlator,
        'extra': extra,
      };

  factory Unit.fromJson(Map<String, dynamic> j) => Unit(
        path: j['path'],
        name: j['name'] ?? '',
        number: (j['number'] as num?)?.toDouble(),
        date: j['date'],
        scanlator: j['scanlator'],
        extra: Map<String, dynamic>.from(j['extra'] ?? const {}),
      );
}

class CatalogPage {
  const CatalogPage(this.entries, {required this.hasNextPage});
  final List<Entry> entries;
  final bool hasNextPage;
}

class VideoStream {
  const VideoStream({
    required this.url,
    required this.quality,
    this.headers = const {},
    this.subtitles = const [],
    this.audio = const [],
  });

  final String url;
  final String quality;
  final Map<String, String> headers;
  final List<MediaTrack> subtitles;
  final List<MediaTrack> audio;
}

class MediaTrack {
  const MediaTrack(this.url, this.label);
  final String url;
  final String label;
}

/// Reading / watching progress for one unit.
class UnitProgress {
  UnitProgress({this.read = false, this.position = 0, this.updatedAt});

  bool read;

  /// Novels: scroll fraction 0..1. Anime: seconds.
  double position;
  DateTime? updatedAt;

  Map<String, dynamic> toJson() => {
        'read': read,
        'position': position,
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory UnitProgress.fromJson(Map<String, dynamic> j) => UnitProgress(
        read: j['read'] ?? false,
        position: (j['position'] as num?)?.toDouble() ?? 0,
        updatedAt: j['updatedAt'] != null ? DateTime.tryParse(j['updatedAt']) : null,
      );
}

/// Where a title sits in your list, MyAnimeList style.
enum ListStatus {
  current,
  completed,
  paused,
  dropped,
  planned,
  repeating;

  String label(MediaKind k) => switch (this) {
        current => k == MediaKind.anime ? 'Watching' : 'Reading',
        completed => 'Completed',
        paused => 'On hold',
        dropped => 'Dropped',
        planned => k == MediaKind.anime ? 'Plan to watch' : 'Plan to read',
        repeating => k == MediaKind.anime ? 'Rewatching' : 'Rereading',
      };

  /// Label that covers both kinds, for mixed lists.
  String get shortLabel => switch (this) {
        current => 'In progress',
        completed => 'Completed',
        paused => 'On hold',
        dropped => 'Dropped',
        planned => 'Planned',
        repeating => 'Repeating',
      };

  /// The words MyAnimeList's XML export uses.
  String mal(MediaKind k) => switch (this) {
        current || repeating => k == MediaKind.anime ? 'Watching' : 'Reading',
        completed => 'Completed',
        paused => 'On-Hold',
        dropped => 'Dropped',
        planned => k == MediaKind.anime ? 'Plan to Watch' : 'Plan to Read',
      };

  static ListStatus? fromMal(String? s) => switch ((s ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]'), '')) {
        'watching' || 'reading' || '1' => current,
        'completed' || '2' => completed,
        'onhold' || '3' => paused,
        'dropped' || '4' => dropped,
        'plantowatch' || 'plantoread' || '6' => planned,
        _ => null,
      };
}

/// Your own record of a title: list status, score, dates, notes.
class Tracking {
  Tracking({
    this.status,
    this.score,
    this.startedAt,
    this.finishedAt,
    this.repeats = 0,
    this.notes = '',
    this.manualProgress,
    this.totalUnits,
    this.malId,
    this.updatedAt,
    this.addonId,
    this.addonSeason,
  });

  ListStatus? status;

  /// 1..10, or null for no score.
  int? score;
  DateTime? startedAt;
  DateTime? finishedAt;

  /// Times rewatched / reread.
  int repeats;
  String notes;

  /// Episodes/chapters done when Ink has no per-unit marks (e.g. imported from MAL).
  int? manualProgress;

  /// Known length, when the source's list is incomplete or missing.
  int? totalUnits;
  int? malId;
  DateTime? updatedAt;

  /// The title's ID for Stremio addons (`tt0388629`, `kitsu:12`), set by you.
  String? addonId;

  /// Season to ask addons for, for IMDb shows split into seasons.
  int? addonSeason;

  void clear() {
    status = score = startedAt = finishedAt = manualProgress = malId = null;
    addonId = null;
    addonSeason = null;
    repeats = 0;
    notes = '';
  }

  bool get isEmpty =>
      status == null && score == null && startedAt == null && finishedAt == null && repeats == 0 && notes.isEmpty && manualProgress == null && malId == null && addonId == null;

  Map<String, dynamic> toJson() => {
        if (status != null) 'status': status!.name,
        if (score != null) 'score': score,
        if (startedAt != null) 'startedAt': startedAt!.toIso8601String(),
        if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
        if (repeats != 0) 'repeats': repeats,
        if (notes.isNotEmpty) 'notes': notes,
        if (manualProgress != null) 'manualProgress': manualProgress,
        if (totalUnits != null) 'totalUnits': totalUnits,
        if (malId != null) 'malId': malId,
        if (addonId != null) 'addonId': addonId,
        if (addonSeason != null) 'addonSeason': addonSeason,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory Tracking.fromJson(Map<String, dynamic>? j) {
    if (j == null) return Tracking();
    DateTime? d(String k) => j[k] is String ? DateTime.tryParse(j[k]) : null;
    return Tracking(
      status: ListStatus.values.asNameMap()[j['status']],
      score: (j['score'] as num?)?.toInt(),
      startedAt: d('startedAt'),
      finishedAt: d('finishedAt'),
      repeats: (j['repeats'] as num?)?.toInt() ?? 0,
      notes: j['notes'] ?? '',
      manualProgress: (j['manualProgress'] as num?)?.toInt(),
      totalUnits: (j['totalUnits'] as num?)?.toInt(),
      malId: (j['malId'] as num?)?.toInt(),
      updatedAt: d('updatedAt'),
      addonId: j['addonId'] as String?,
      addonSeason: (j['addonSeason'] as num?)?.toInt(),
    );
  }
}

/// An entry the user keeps in their library, with cached units and progress.
class LibraryItem {
  LibraryItem({
    required this.entry,
    List<Unit>? units,
    Map<String, UnitProgress>? progress,
    DateTime? addedAt,
    this.inLibrary = true,
    this.lastUnitPath,
    this.lastOpenedAt,
    Tracking? tracking,
  })  : units = units ?? [],
        progress = progress ?? {},
        tracking = tracking ?? Tracking(),
        addedAt = addedAt ?? DateTime.now();

  final Entry entry;
  List<Unit> units;
  final Map<String, UnitProgress> progress;
  final DateTime addedAt;

  /// False for entries only tracked for history/progress.
  bool inLibrary;
  String? lastUnitPath;
  DateTime? lastOpenedAt;
  final Tracking tracking;

  /// The list status, or a sensible one when you never picked: started → in progress.
  ListStatus get listStatus {
    if (tracking.status != null) return tracking.status!;
    if (units.isNotEmpty && unreadCount == 0 && const {EntryStatus.completed, EntryStatus.finished}.contains(entry.status)) {
      return ListStatus.completed;
    }
    return progress.values.any((p) => p.read || p.position > 0) || lastOpenedAt != null ? ListStatus.current : ListStatus.planned;
  }

  /// Episodes/chapters finished: marks in Ink, or the imported count, whichever is higher.
  int get doneCount {
    final marked = units.isEmpty ? progress.values.where((p) => p.read).length : units.length - unreadCount;
    final m = tracking.manualProgress ?? 0;
    return marked > m ? marked : m;
  }

  /// Total length when known.
  int? get totalCount => tracking.totalUnits ?? (units.isEmpty ? null : units.length);

  int get unreadCount => units.where((u) => !(progress[u.path]?.read ?? false)).length;

  Unit? get lastUnit {
    if (lastUnitPath == null) return null;
    for (final u in units) {
      if (u.path == lastUnitPath) return u;
    }
    return null;
  }

  /// The unit the "Continue" action should open.
  Unit? get nextUnit {
    final last = lastUnit;
    if (last != null && !(progress[last.path]?.read ?? false)) return last;
    for (final u in units) {
      if (!(progress[u.path]?.read ?? false)) return u;
    }
    return units.isEmpty ? null : units.last;
  }

  double get completion {
    final t = totalCount;
    return t == null || t == 0 ? 0 : (doneCount / t).clamp(0, 1).toDouble();
  }

  Map<String, dynamic> toJson() => {
        'entry': entry.toJson(),
        'units': units.map((u) => u.toJson()).toList(),
        'progress': progress.map((k, v) => MapEntry(k, v.toJson())),
        'addedAt': addedAt.toIso8601String(),
        'inLibrary': inLibrary,
        'lastUnitPath': lastUnitPath,
        'lastOpenedAt': lastOpenedAt?.toIso8601String(),
        if (!tracking.isEmpty || tracking.totalUnits != null) 'tracking': tracking.toJson(),
      };

  factory LibraryItem.fromJson(Map<String, dynamic> j) => LibraryItem(
        entry: Entry.fromJson(Map<String, dynamic>.from(j['entry'])),
        units: (j['units'] as List? ?? const [])
            .map((u) => Unit.fromJson(Map<String, dynamic>.from(u)))
            .toList(),
        progress: (j['progress'] as Map? ?? const {}).map(
            (k, v) => MapEntry(k as String, UnitProgress.fromJson(Map<String, dynamic>.from(v)))),
        addedAt: DateTime.tryParse(j['addedAt'] ?? '') ?? DateTime.now(),
        inLibrary: j['inLibrary'] ?? true,
        lastUnitPath: j['lastUnitPath'],
        lastOpenedAt: j['lastOpenedAt'] != null ? DateTime.tryParse(j['lastOpenedAt']) : null,
        tracking: Tracking.fromJson(j['tracking'] is Map ? Map<String, dynamic>.from(j['tracking']) : null),
      );
}

/// An installable extension listed in a repository index.
class ExtensionListing {
  const ExtensionListing({
    required this.id,
    required this.name,
    required this.kind,
    required this.lang,
    required this.version,
    required this.downloadUrl,
    required this.repoUrl,
    this.iconUrl,
    this.site,
    this.nsfw = false,
    this.raw = const {},
  });

  /// LNReader plugin id, or Aniyomi package name.
  final String id;
  final String name;
  final MediaKind kind;
  final String lang;
  final String version;
  final String downloadUrl;
  final String repoUrl;
  final String? iconUrl;
  final String? site;
  final bool nsfw;
  final Map<String, dynamic> raw;
}

class InkException implements Exception {
  InkException(this.message, {this.hint});
  final String message;
  final String? hint;
  @override
  String toString() => message;
}

import 'dart:typed_data';

import '../core/models.dart';
import 'filters.dart';

/// One browsable content source, novel or anime.
abstract class InkSource {
  SourceRef get ref;

  Future<CatalogPage> popular(int page);
  Future<CatalogPage> latest(int page);
  Future<CatalogPage> search(String query, int page);

  /// The source's filters with their default state. A fresh list on each call.
  Future<List<SourceFilter>> filters() async => const [];

  /// Browse or search with [filters] applied.
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) => search(query, page);

  /// Whether filters still apply when there is a search query (LNReader: no).
  bool get filtersApplyToSearch => true;

  /// Full details plus the chapter / episode list, in reading order (first unit first).
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress});

  /// Headers covers need (referer, user agent).
  Map<String, String> get imageHeaders => const {};

  /// Absolute web URL for "open in browser", if known.
  String? webUrl(Entry entry) => null;
}

abstract class NovelSource extends InkSource {
  /// Chapter body as HTML.
  Future<String> chapter(Unit unit);
}

abstract class AnimeSource extends InkSource {
  Future<List<VideoStream>> videos(Unit episode);
}

/// One page of a manga chapter.
class MangaPage {
  const MangaPage({required this.index, this.url = '', this.imageUrl});
  final int index;
  final String url;
  final String? imageUrl;

  Map<String, dynamic> toJson() => {'index': index, 'url': url, 'imageUrl': imageUrl};
}

abstract class MangaSource extends InkSource {
  /// The pages of a chapter, in reading order.
  Future<List<MangaPage>> pages(Unit chapter);

  /// One page's picture, as encoded image bytes.
  Future<Uint8List> image(MangaPage page);
}

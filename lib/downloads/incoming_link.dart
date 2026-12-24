/// What comes before the path when Android opens a .torrent file with Ink.
const torrentFileLink = 'torrent-file:';

/// The download link inside something Ink was opened with: a `magnet:` link,
/// or `ink://download?url=<link>` (the link URL-encoded). Anything else is null.
String? parseIncomingLink(String arg) {
  final a = arg.trim();
  if (a.toLowerCase().startsWith('magnet:?')) return a;
  final u = Uri.tryParse(a);
  if (u == null || u.scheme.toLowerCase() != 'ink') return null;
  final what = u.host.isNotEmpty ? u.host : (u.pathSegments.isNotEmpty ? u.pathSegments.first : '');
  if (what != 'download' && what != 'add') return null;
  final link = (u.queryParameters['url'] ?? '').trim();
  final ok = link.toLowerCase().startsWith('magnet:?') || RegExp(r'^https?://', caseSensitive: false).hasMatch(link);
  return ok ? link : null;
}

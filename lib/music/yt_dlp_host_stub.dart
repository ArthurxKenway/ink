import 'yt_dlp.dart';

/// The web preview can't run programs, so it has no Music tab.
class YtDlpHostImpl implements YtDlpHost {
  @override
  bool get supported => false;
  @override
  Future<String?> installed() async => null;
  @override
  Future<String> install({void Function(double progress)? onProgress}) => throw UnsupportedError('No yt-dlp on the web');
  @override
  Future<bool> update(String exe) async => false;
  @override
  YtRun run(String exe, List<String> args) => throw UnsupportedError('No yt-dlp on the web');
}

typedef PcFile = ({String path, int size});

Future<({List<String> folders, List<PcFile> programs})> listFolder(String path) async => (folders: const <String>[], programs: const <PcFile>[]);
Future<List<PcFile>> findPrograms(String folder, {int depth = 5}) async => const [];
Future<int> folderSize(String path) async => 0;
Future<void> copyFolder(String from, String to, {required void Function(double) onProgress, required bool Function() cancelled}) => throw UnsupportedError('');
Future<void> deleteFolder(String path) async {}
bool fileExists(String? path) => false;
Future<void> downloadFile(String url, String to, {required int size, required void Function(int bytes) onProgress, required bool Function() cancelled}) => throw UnsupportedError('');

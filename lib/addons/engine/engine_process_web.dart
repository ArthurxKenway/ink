/// The web build can't run programs; the engine is never available there.
class EngineProcess {
  List<String> get logs => const [];
  Future<int> get exitCode => Future.value(0);
  void kill() {}
}

bool get engineSupported => false;

String engineFileName() => '';

Future<String?> findEngine() async => null;

Future<EngineProcess> spawnEngine(String exe, int port) => throw UnsupportedError('No local programs on the web');

Future<String?> findBundled(String name) async => null;
Future<EngineProcess> spawnProgram(String exe, List<String> args, {String? cwd}) => throw UnsupportedError('No local programs on the web');
Future<String> dataFolder(String name) async => '';
String defaultDownloadDir() => '';
int get selfPid => 0;
List<String> get aria2PlatformArgs => const [];
Future<bool> fileExists(String path) async => false;
Future<String?> writeTemp(String name, String text) async => null;
Future<void> deleteQuietly(String path) async {}

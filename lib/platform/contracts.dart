import 'dart:convert';
import 'dart:typed_data';

/// Simple named-document storage (JSON files on desktop).
abstract class KvBackend {
  Future<String?> read(String name);
  Future<void> write(String name, String content);
  Future<void> delete(String name);
  Future<List<String>> list(String prefix);

  /// Where files live, for display in Settings. Null when in-memory.
  String? get location;
}

class InkRequest {
  InkRequest(this.url, {this.method = 'GET', Map<String, String>? headers, this.body})
      : headers = headers ?? {};

  final String url;
  final String method;
  final Map<String, String> headers;
  final Uint8List? body;
}

class InkResponse {
  InkResponse({
    required this.status,
    required this.url,
    required this.headers,
    required this.bytes,
    this.statusText = '',
  });

  final int status;
  final String statusText;

  /// Final URL after redirects.
  final String url;
  final Map<String, String> headers;
  final Uint8List bytes;

  bool get ok => status >= 200 && status < 300;
  String? get contentType => headers['content-type'];

  String decode([String? charset]) {
    final cs = (charset ??
            RegExp(r'charset=([^;]+)', caseSensitive: false)
                .firstMatch(contentType ?? '')
                ?.group(1) ??
            'utf-8')
        .trim()
        .toLowerCase();
    if (cs == 'iso-8859-1' || cs == 'latin1' || cs == 'windows-1252') {
      return latin1.decode(bytes, allowInvalid: true);
    }
    // Other legacy charsets (gbk, shift_jis...) are not decoded yet; UTF-8 is the
    // overwhelming majority of plugin sites.
    return utf8.decode(bytes, allowMalformed: true);
  }

  dynamic json() => jsonDecode(decode());
}

abstract class InkHttpClient {
  Future<InkResponse> send(InkRequest request);

  Future<InkResponse> get(String url, {Map<String, String>? headers}) =>
      send(InkRequest(url, headers: headers));

  /// URL to hand to an image widget. On the web preview this routes through the dev proxy.
  String imageUrl(String url, Map<String, String> headers) => url;

  /// Whether image widgets may pass request headers directly.
  bool get imageHeadersSupported => true;
}

/// Minimal JavaScript engine surface the LNReader runtime needs.
abstract class JsEngine {
  /// Called synchronously from JS via __inkHost(channel, json).
  void Function(String channel, String payload)? onHost;

  /// Evaluate in global scope, then drain the job queue. Returns the result as a string.
  String eval(String code, {String name = '<eval>'});

  void dispose();

  String get description;
}

class JsEngineException implements Exception {
  JsEngineException(this.message);
  final String message;
  @override
  String toString() => 'JavaScript error: $message';
}

/// Launches the Aniyomi bridge process. Desktop only.
abstract class BridgeLauncher {
  bool get supported;

  /// Starts the bridge and returns the base URL it listens on.
  Future<Uri> start({required String javaPath, required String jarPath, required String dataDir, required String token, String? dns, bool splitTls = false});
  Future<void> stop();
  Stream<String> get logs;
  Future<String?> findJava();
  Future<String?> defaultJar();
}

/// Each platform file also provides:
///   Future<String?> saveTextFile(String suggestedName, String content)  -> saved path, or null if cancelled
///   Future<String?> openTextFile()                                       -> file contents, or null if cancelled
///   Future<void> revealFile(String path)                                 -> shows it in the file manager

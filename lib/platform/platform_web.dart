// Web build: used only to preview the interface in a browser during development.
// Network requests go through tools/devproxy.mjs (browsers block cross-origin
// requests and forbid headers like User-Agent), selected with
//   --dart-define=INK_DEV_PROXY=http://localhost:8787
import 'dart:typed_data';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:file_selector/file_selector.dart' show XTypeGroup;
import 'package:http/http.dart' as http;

import 'contracts.dart';

const bool isDesktop = false;
const _proxy = String.fromEnvironment('INK_DEV_PROXY');

Future<KvBackend> openKv() async => _MemoryKv();

class _MemoryKv implements KvBackend {
  final Map<String, String> _m = {};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => _m[name];
  @override
  Future<void> write(String name, String content) async => _m[name] = content;
  @override
  Future<void> delete(String name) async => _m.remove(name);
  @override
  Future<List<String>> list(String prefix) async =>
      _m.keys.where((k) => k.startsWith('$prefix/')).toList();
}

InkHttpClient createHttp() => _WebHttp();

class _WebHttp extends InkHttpClient {
  @override
  Future<InkResponse> send(InkRequest r) async {
    if (_proxy.isEmpty) {
      final req = http.Request(r.method, Uri.parse(r.url))..headers.addAll(r.headers);
      if (r.body != null) req.bodyBytes = r.body!;
      final res = await http.Response.fromStream(await req.send());
      return InkResponse(status: res.statusCode, url: r.url, headers: res.headers, bytes: res.bodyBytes);
    }
    final res = await http.post(
      Uri.parse('$_proxy/fetch'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'url': r.url,
        'method': r.method,
        'headers': r.headers,
        'body': r.body == null ? null : base64Encode(r.body!),
      }),
    );
    if (res.statusCode != 200) throw Exception('dev proxy: ${res.body}');
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    if (j['error'] != null) throw Exception(j['error']);
    return InkResponse(
      status: j['status'],
      statusText: j['statusText'] ?? '',
      url: j['url'],
      headers: Map<String, String>.from(j['headers']),
      bytes: base64Decode(j['body']),
    );
  }

  @override
  String imageUrl(String url, Map<String, String> headers) {
    if (_proxy.isEmpty) return url;
    final h = base64Url.encode(utf8.encode(jsonEncode(headers)));
    return '$_proxy/img?u=${Uri.encodeComponent(url)}&h=$h';
  }

  @override
  bool get imageHeadersSupported => false;
}

JsEngine createJsEngine() => _BrowserJsEngine();

/// Uses the browser's own engine. Promises run on the browser's microtask queue.
class _BrowserJsEngine extends JsEngine {
  _BrowserJsEngine() {
    globalContext['__inkHost'] = ((JSString c, JSString p) {
      onHost?.call(c.toDart, p.toDart);
      return ''.toJS;
    }).toJS;
  }

  @override
  String get description => 'Browser JS (preview)';

  @override
  String eval(String code, {String name = '<eval>'}) {
    try {
      final r = globalContext.callMethod<JSAny?>('eval'.toJS, code.toJS);
      return r?.dartify()?.toString() ?? 'undefined';
    } catch (e) {
      throw JsEngineException(e.toString());
    }
  }

  @override
  void dispose() {}
}

Future<String?> saveTextFile(String suggestedName, String content,
        {List<String> extensions = const ['json'], String label = 'Ink backup'}) async =>
    throw UnsupportedError('Saving files needs the app.');
Uint8List gunzip(Uint8List b) => throw UnsupportedError('Gzipped files need the app.');
Future<String?> openTextFile({List<String> extensions = const ['json'], String label = 'Ink backup'}) async =>
    throw UnsupportedError('Opening files needs the app.');
Future<String?> pickImageFile({String folder = 'art'}) async => null;

Future<void> revealFile(String path) async {}

bool get canRevealFiles => false;

List<XTypeGroup>? pickTypes(String label, List<String> extensions) => [XTypeGroup(label: label, extensions: extensions)];

Future<void> writeFileBytes(String path, Uint8List bytes) => throw UnsupportedError('files');

/// Browsers resolve names themselves; nothing to switch here.
void setDnsOverHttps(String? provider) {}
void setSplitProxy(int? port) {}

BridgeLauncher createBridgeLauncher() => _NoBridge();

class _NoBridge implements BridgeLauncher {
  @override
  bool get supported => false;
  @override
  Stream<String> get logs => const Stream.empty();
  @override
  Future<String?> findJava() async => null;
  @override
  Future<String?> defaultJar() async => null;
  @override
  Future<Uri> start({required String javaPath, required String jarPath, required String dataDir, required String token, String? dns, bool splitTls = false}) =>
      throw UnsupportedError('The Aniyomi bridge needs the desktop build');
  @override
  Future<void> stop() async {}
}


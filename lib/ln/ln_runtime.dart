import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/models.dart';
import '../core/store.dart';
import '../platform/platform.dart';

/// Hosts LNReader plugins in an embedded JS engine.
///
/// The JS side lives in tools/lnruntime (bundled to assets/js/ln_runtime.js) and
/// provides the module set LNReader exposes to plugins: cheerio, htmlparser2,
/// dayjs, urlencode and the @libs/* helpers. This class supplies the host half:
/// HTTP, timers, persistent plugin storage and call results.
class LnRuntime {
  LnRuntime(this._http, this._store);

  final InkHttpClient _http;
  final Store _store;
  JsEngine? _engine;
  Future<void>? _ready;

  final Map<int, Completer<dynamic>> _calls = {};
  int _callSeq = 0;
  final Map<String, Map<String, dynamic>> _storage = {};
  final List<String> log = [];

  String get engineName => _engine?.description ?? 'not started';

  Future<void> ensureReady() => _ready ??= _start().onError((Object e, StackTrace s) {
        // Not kept, so the next try starts afresh.
        _ready = null;
        Error.throwWithStackTrace(e, s);
      });

  Future<void> _start() async {
    final code = await rootBundle.loadString('assets/js/ln_runtime.js');
    final e = createJsEngine();
    e.onHost = _onHost;
    e.eval(code, name: 'ln_runtime.js');
    _engine = e;
  }

  JsEngine get _js => _engine!;

  /// Loads plugin source; returns the plugin's self-description.
  Future<Map<String, dynamic>> load(String pluginId, String code) async {
    await ensureReady();
    final stored = await _store.readJson('ln_storage/$pluginId');
    _storage[pluginId] = stored is Map ? Map<String, dynamic>.from(stored) : {};
    final out = _js.eval(
      '__ink.load(${jsonEncode(pluginId)}, ${jsonEncode(code)}, ${jsonEncode(jsonEncode(_storage[pluginId]))})',
      name: 'plugin:$pluginId',
    );
    return Map<String, dynamic>.from(jsonDecode(out));
  }

  void unload(String pluginId) {
    if (_engine == null) return;
    _js.eval('__ink.unload(${jsonEncode(pluginId)})');
  }

  Future<dynamic> call(String pluginId, String method, List<Object?> args) async {
    await ensureReady();
    final id = ++_callSeq;
    final c = Completer<dynamic>();
    _calls[id] = c;
    _js.eval('__ink.call($id, ${jsonEncode(pluginId)}, ${jsonEncode(method)}, ${jsonEncode(jsonEncode(args))})');
    return c.future.timeout(const Duration(minutes: 2), onTimeout: () {
      _calls.remove(id);
      throw InkException('The source took too long to respond.');
    });
  }

  /// Plugin settings are stored through the same storage the plugin reads.
  Map<String, dynamic> storageOf(String pluginId) => _storage[pluginId] ?? const {};

  void setStorageValue(String pluginId, String key, Object? value) {
    final m = _storage.putIfAbsent(pluginId, () => {});
    final item = {'created': DateTime.now().toIso8601String(), 'value': value};
    m[key] = item;
    _persist(pluginId);
    if (_engine != null) {
      _safeEval('__ink.setStorage(${jsonEncode(pluginId)}, ${jsonEncode(key)}, ${jsonEncode(jsonEncode(item))})');
    }
  }

  void _persist(String pluginId) =>
      _store.writeLater('ln_storage/$pluginId', () => _storage[pluginId] ?? {});

  // ------------------------------------------------------------ host channel

  void _onHost(String channel, String payload) {
    final p = jsonDecode(payload) as Map<String, dynamic>;
    switch (channel) {
      case 'fetch':
        _fetch(p);
      case 'timer':
        Timer(Duration(milliseconds: (p['ms'] as num).toInt()), () => _safeEval('__ink.onTimer(${p['id']})'));
      case 'done':
        final c = _calls.remove(p['callId']);
        if (c == null) return;
        if (p['ok'] == true) {
          c.complete(p['value']);
        } else {
          final err = Map<String, dynamic>.from(p['error'] ?? {});
          c.completeError(InkException(err['message']?.toString() ?? 'Plugin error', hint: _hintFor(err)));
        }
      case 'storage':
        final id = p['plugin'] as String;
        final m = _storage.putIfAbsent(id, () => {});
        switch (p['op']) {
          case 'set':
            m[p['key']] = p['value'];
          case 'delete':
            m.remove(p['key']);
          case 'clear':
            m.clear();
        }
        _persist(id);
      case 'log':
        final line = '[${p['level']}] ${p['msg']}';
        log.add(line);
        if (log.length > 500) log.removeRange(0, 100);
        if (kDebugMode) debugPrint('plugin $line');
    }
  }

  String? _hintFor(Map<String, dynamic> err) {
    final msg = '${err['message']} ${err['code']}'.toLowerCase();
    if (msg.contains('cloudflare') || msg.contains('webview') || msg.contains('captcha') || err['status'] == 403) {
      return 'The site is asking for a browser check (usually Cloudflare). Wait a few minutes and retry, or turn on Private DNS and Split connection start in Settings → Network if it’s blocked where you are.';
    }
    return null;
  }

  void _safeEval(String code) {
    try {
      _js.eval(code);
    } catch (e) {
      debugPrint('LnRuntime: $e');
    }
  }

  Future<void> _fetch(Map<String, dynamic> p) async {
    final id = p['id'];
    Map<String, dynamic> resp;
    try {
      final headers = Map<String, String>.from(
          (p['headers'] as Map? ?? {}).map((k, v) => MapEntry(k.toString(), v.toString())));
      final body = _encodeBody(p['body'], headers);
      final r = await _http.send(InkRequest(p['url'], method: p['method'] ?? 'GET', headers: headers, body: body));
      final ct = r.contentType ?? '';
      final textual = ct.isEmpty || RegExp(r'text|json|xml|javascript|html', caseSensitive: false).hasMatch(ct);
      resp = {
        'status': r.status,
        'statusText': r.statusText,
        'url': r.url,
        'redirected': r.url != p['url'],
        'headers': r.headers,
        'text': textual ? r.decode(p['encoding'] as String?) : '',
        'b64': textual ? null : base64Encode(r.bytes),
      };
    } catch (e) {
      resp = {'error': 'Network request failed: $e'};
    }
    _safeEval('__ink.onFetch($id, ${jsonEncode(jsonEncode(resp))})');
  }

  Uint8List? _encodeBody(dynamic body, Map<String, String> headers) {
    if (body == null) return null;
    final b = Map<String, dynamic>.from(body);
    switch (b['type']) {
      case 'text':
        return utf8.encode(b['value'] as String);
      case 'bytes':
        return base64Decode(b['b64'] as String);
      case 'form':
        final boundary = '----InkForm${DateTime.now().microsecondsSinceEpoch}';
        headers.removeWhere((k, _) => k.toLowerCase() == 'content-type');
        headers['Content-Type'] = 'multipart/form-data; boundary=$boundary';
        final sb = StringBuffer();
        for (final e in (b['entries'] as List)) {
          sb
            ..write('--$boundary\r\n')
            ..write('Content-Disposition: form-data; name="${e[0]}"\r\n\r\n')
            ..write('${e[1]}\r\n');
        }
        sb.write('--$boundary--\r\n');
        return utf8.encode(sb.toString());
    }
    return null;
  }
}

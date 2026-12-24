import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_windows/webview_windows.dart' as win;

import '../platform/android_native.dart';
import 'unblock_proxy.dart';

/// Where the Web tab works: Windows (WebView2) and Android (the system WebView).
bool get webBrowserSupported => onAndroid || (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);

Future<void>? _environment;

/// Sends pages through Ink's proxy (unblocking and ad blocking). It applies to the
/// whole app and has to be set before the first page.
Future<void> ensureWebEnvironment() => _environment ??= () async {
      final port = await UnblockProxy.instance.start();
      if (port == null) return;
      if (onAndroid) {
        await AndroidNative.call<bool>('webProxy', {'port': port});
      } else {
        await win.WebviewController.initializeEnvironment(additionalArguments: '--proxy-server=http://127.0.0.1:$port');
      }
    }();

/// Something a page did that Ink handles instead of the browser.
class PageRequest {
  const PageRequest(this.kind, this.url, {this.clicked = false, this.cookies = '', this.userAgent = ''});

  /// `magnet`, `download` or `newWindow`.
  final String kind;
  final String url;

  /// A new window you opened with a tap or click, not the page on its own.
  final bool clicked;

  /// The page's cookies for [url], as a `Cookie:` header value.
  final String cookies, userAgent;
}

/// One browser page, whichever engine draws it.
abstract class WebPage {
  factory WebPage() => onAndroid ? _AndroidPage() : _WindowsPage();

  /// What the page tells Ink. Set these before [start].
  void Function(String url)? onUrl;
  void Function(String title)? onTitle;
  void Function(bool loading)? onLoading;
  void Function(bool back, bool forward)? onHistory;
  void Function(PageRequest r)? onRequest;

  /// The system closed the page (Android does, to free memory). [start] makes a new one.
  void Function()? onGone;

  Future<void> start();
  Future<void> load(String url);

  /// Runs [code] in every page before the page's own scripts; null for none.
  Future<void> setPageScript(String? code);

  /// Runs [code] in the open page and returns its result.
  Future<Object?> run(String code);
  Future<void> setHidden(bool hidden);
  Future<void> reload();
  Future<void> stop();
  Future<void> back();
  Future<void> forward();
  Future<void> dispose();
  Widget view();
}

class _WindowsPage implements WebPage {
  final _web = win.WebviewController();
  final _subs = <StreamSubscription<Object?>>[];
  String? _script;

  @override
  void Function(String url)? onUrl;
  @override
  void Function(String title)? onTitle;
  @override
  void Function(bool loading)? onLoading;
  @override
  void Function(bool back, bool forward)? onHistory;
  @override
  void Function(PageRequest r)? onRequest;
  @override
  void Function()? onGone;

  @override
  Future<void> start() async {
    await _web.initialize();
    await _web.setBackgroundColor(const Color(0xFF0A0D12));
    // New windows come to Ink: tabs for your clicks, blocked pop-ups otherwise.
    await _web.setPopupWindowPolicy(win.WebviewPopupWindowPolicy.deny);
    _subs
      ..add(_web.url.listen((u) => onUrl?.call(u)))
      ..add(_web.title.listen((t) => onTitle?.call(t)))
      ..add(_web.loadingState.listen((s) => onLoading?.call(s == win.LoadingState.loading)))
      ..add(_web.historyChanged.listen((h) => onHistory?.call(h.canGoBack, h.canGoForward)))
      ..add(_web.intercepts.listen((i) => onRequest?.call(PageRequest(i.kind, i.url, clicked: i.mimeType == 'user', cookies: i.cookies, userAgent: i.userAgent))));
  }

  @override
  Future<void> load(String url) => _web.loadUrl(url);

  @override
  Future<void> setPageScript(String? code) async {
    final old = _script;
    _script = null;
    if (old != null) await _web.removeScriptToExecuteOnDocumentCreated(old);
    if (code != null) _script = await _web.addScriptToExecuteOnDocumentCreated(code);
  }

  @override
  Future<Object?> run(String code) async => await _web.executeScript(code);
  @override
  Future<void> setHidden(bool hidden) => _web.setHidden(hidden);
  @override
  Future<void> reload() => _web.reload();
  @override
  Future<void> stop() => _web.stop();
  @override
  Future<void> back() => _web.goBack();
  @override
  Future<void> forward() => _web.goForward();

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _web.dispose();
  }

  @override
  Widget view() => win.Webview(_web);
}

/// The other end is WebTabs.kt.
class _AndroidPage implements WebPage {
  static int _ids = 0;
  int _id = 0;
  StreamSubscription<Object?>? _sub;

  @override
  void Function(String url)? onUrl;
  @override
  void Function(String title)? onTitle;
  @override
  void Function(bool loading)? onLoading;
  @override
  void Function(bool back, bool forward)? onHistory;
  @override
  void Function(PageRequest r)? onRequest;
  @override
  void Function()? onGone;

  Future<T?> _call<T>(String method, [Map<String, Object?> more = const {}]) => AndroidNative.call<T>(method, {'id': _id, ...more});

  @override
  Future<void> start() async {
    // A new id each time, so a page started again gets a new view too.
    _id = ++_ids;
    _sub ??= AndroidNative.web.listen(_event);
    await _call<void>('webOpen');
  }

  void _event(Map<Object?, Object?> e) {
    if (e['id'] != _id) return;
    String s(String k) => e[k] as String? ?? '';
    switch (e['kind']) {
      case 'url':
        onUrl?.call(s('url'));
      case 'title':
        onTitle?.call(s('title'));
      case 'loading':
        onLoading?.call(e['on'] == true);
      case 'history':
        onHistory?.call(e['back'] == true, e['forward'] == true);
      case 'magnet':
        onRequest?.call(PageRequest('magnet', s('url')));
      case 'download':
        onRequest?.call(PageRequest('download', s('url'), cookies: s('cookies'), userAgent: s('agent')));
      case 'newWindow':
        onRequest?.call(PageRequest('newWindow', s('url'), clicked: e['user'] == true));
      case 'gone':
        onGone?.call();
    }
  }

  @override
  Future<void> load(String url) => _call<void>('webLoad', {'url': url});
  @override
  Future<void> setPageScript(String? code) => _call<void>('webScript', {'code': code});
  @override
  Future<Object?> run(String code) async => jsonDecode(await _call<String>('webRun', {'code': code}) ?? 'null');
  @override
  Future<void> setHidden(bool hidden) => _call<void>('webHidden', {'hidden': hidden});
  @override
  Future<void> reload() => _call<void>('webReload');
  @override
  Future<void> stop() => _call<void>('webStop');
  @override
  Future<void> back() => _call<void>('webBack');
  @override
  Future<void> forward() => _call<void>('webForward');

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _call<void>('webClose');
  }

  @override
  Widget view() => AndroidView(
        key: ValueKey(_id),
        viewType: 'app.ink/web',
        creationParams: _id,
        creationParamsCodec: const StandardMessageCodec(),
        // The page scrolls and zooms itself.
        gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
      );
}

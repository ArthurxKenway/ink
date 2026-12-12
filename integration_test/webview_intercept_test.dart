import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_windows/webview_windows.dart';

/// Needs the local test page on 127.0.0.1:8795 (a magnet link, a .zip link and
/// a Content-Disposition download, with a cookie set).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('magnets and downloads are handed to the app', (tester) async {
    final c = WebviewController();
    await c.initialize();
    final got = <WebviewIntercept>[];
    c.intercepts.listen(got.add);
    await tester.pumpWidget(MaterialApp(home: Webview(c)));
    await c.loadUrl('http://127.0.0.1:8795/');
    await c.loadingState.firstWhere((s) => s == LoadingState.navigationCompleted).timeout(const Duration(seconds: 15));

    Future<WebviewIntercept> click(String id) async {
      final before = got.length;
      await c.executeScript('document.getElementById("$id").click()');
      for (var i = 0; i < 60 && got.length == before; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(got.length, before + 1, reason: 'nothing intercepted for #$id');
      return got.last;
    }

    final m = await click('m');
    expect(m.kind, 'magnet');
    expect(m.url, startsWith('magnet:?xt=urn:btih:0123'));

    final z = await click('z');
    expect(z.kind, 'download');
    expect(z.url, 'http://127.0.0.1:8795/files/game.zip');
    expect(z.cookies, contains('session=abc123'));
    expect(z.userAgent, contains('Mozilla'));

    final d = await click('d');
    expect(d.kind, 'download');
    expect(d.url, 'http://127.0.0.1:8795/download?id=7');
    expect(d.cookies, contains('session=abc123'));

    expect(await c.executeScript('location.href'), 'http://127.0.0.1:8795/');

    // A pop-up the page opens by itself comes to the app, marked as not clicked.
    final before = got.length;
    await c.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
    await c.loadUrl('http://127.0.0.1:8795/autopop'); // opens a window from its own script
    for (var i = 0; i < 60 && got.length == before; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(got.last.kind, 'newWindow');
    expect(got.last.url, 'http://127.0.0.1:8795/popup');
    expect(got.last.mimeType, 'script');

    // The page itself stayed put each time.
    expect(await c.executeScript('location.href'), 'http://127.0.0.1:8795/autopop');
    // ignore: avoid_print
    print('INTERCEPTS: ${[for (final i in got) '${i.kind} ${i.url} cookies=${i.cookies}']}');
    await c.dispose();
  });
}

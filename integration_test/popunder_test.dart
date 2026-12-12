import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ink/browser/ad_block.dart';
import 'package:webview_windows/webview_windows.dart';

/// Needs a local page on 127.0.0.1:8796 that opens an ad window on any click
/// outside its link. Real clicks go into WebView2 through the widget.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pop-unders are told apart from links you click', (tester) async {
    final c = WebviewController();
    await c.initialize();
    await c.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
    await c.addScriptToExecuteOnDocumentCreated(adBlockPageScript);
    final opened = <(String, bool)>[];
    c.intercepts.listen((i) async {
      if (i.kind != 'newWindow') return;
      final last = await c.executeScript('[window.__inkLink || "", Date.now() - (window.__inkClickAt || 0)]');
      opened.add((i.url, i.mimeType == 'user' && openedByYourClick(i.url, last)));
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 800, height: 600, child: Webview(c)))));
    await c.loadUrl('http://127.0.0.1:8796/');
    await c.loadingState.firstWhere((s) => s == LoadingState.navigationCompleted).timeout(const Duration(seconds: 20));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Common ad boxes are hidden.
    expect(await c.executeScript('getComputedStyle(document.getElementById("adbox")).display'), 'none');

    Future<void> waitFor(int n) async {
      for (var i = 0; i < 50 && opened.length < n; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final box = tester.getRect(find.byType(Webview));
    await tester.tapAt(box.topLeft + const Offset(300, 450)); // empty page area
    await waitFor(1);
    await tester.tapAt(box.topLeft + const Offset(300, 100)); // the real link
    await waitFor(2);
    // ignore: avoid_print
    print('POPUNDER: $opened');
    expect(opened, [('http://127.0.0.1:8796/ad', false), ('http://127.0.0.1:8796/real', true)]);
    await c.dispose();
  });
}

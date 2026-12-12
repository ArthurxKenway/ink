import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ink/browser/unblock_proxy_io.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';
import 'package:webview_windows/webview_windows.dart';

class _Kv implements KvBackend {
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => null;
  @override
  Future<void> write(String name, String content) async {}
  @override
  Future<void> delete(String name) async {}
  @override
  Future<List<String>> list(String prefix) async => [];
}

/// Loads a real site in WebView2 through Ink's unblocking proxy, split start on.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WebView2 pages go through the unblocking proxy', (tester) async {
    App.settings = Settings(Store(_Kv()))..splitTls = true;
    final port = await UnblockProxy.instance.start();
    await WebviewController.initializeEnvironment(additionalArguments: '--proxy-server=http://127.0.0.1:$port');
    final c = WebviewController();
    await c.initialize();
    await tester.pumpWidget(MaterialApp(home: Webview(c)));
    await c.loadUrl('https://www.gutenberg.org/');
    await c.loadingState.firstWhere((s) => s == LoadingState.navigationCompleted).timeout(const Duration(seconds: 30));
    final title = await c.executeScript('document.title');
    // ignore: avoid_print
    print('PROXY: title="$title", connections through the proxy: ${UnblockProxy.instance.served}');
    expect(UnblockProxy.instance.served, greaterThan(0));
    expect('$title', contains('Gutenberg'));
    await c.dispose();
  });
}

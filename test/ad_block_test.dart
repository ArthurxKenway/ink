import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink/browser/ad_block.dart';
import 'package:ink/browser/unblock_proxy_io.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';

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

void main() {
  setUpAll(() {
    HttpOverrides.global = null;
    App.settings = Settings(Store(_Kv()));
  });

  test('block lists: hosts files, domain lists, simple adblock rules', () {
    final d = parseBlockList('''
# comment
0.0.0.0 ads.example.com
127.0.0.1 track.example.net # trailing note
0.0.0.0 localhost
plain.example.org
||pop.example.io^
||cdn.example.io^\$third-party
||example.com/banner.png
example.com##.ad
! adblock comment
[Adblock Plus 2.0]
''');
    expect(d, {'ads.example.com', 'track.example.net', 'plain.example.org', 'pop.example.io', 'cdn.example.io'});
  });

  test('blocks sites and their subdomains, follows the switch', () {
    final a = AdBlocker.instance;
    App.settings.adBlock = true;
    App.settings.adBlockDomains = {'mine.example'};
    expect(a.blocks('securepubads.g.doubleclick.net'), isTrue);
    expect(a.blocks('doubleclick.net'), isTrue);
    expect(a.blocks('x.mine.example'), isTrue);
    expect(a.blocks('notdoubleclick.net'), isFalse);
    expect(a.blocks('example.com'), isFalse);
    App.settings.adBlock = false;
    expect(a.blocks('doubleclick.net'), isFalse);
    App.settings.adBlock = true;
  });

  test('the proxy refuses blocked sites', () async {
    final port = await UnblockProxy.instance.start();
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port!);
    s.write('CONNECT ads.doubleclick.net:443 HTTP/1.1\r\nHost: ads.doubleclick.net\r\n\r\n');
    final reply = String.fromCharCodes(await s.first);
    expect(reply, startsWith('HTTP/1.1 403'));
    s.destroy();
    expect(AdBlocker.instance.blocked, greaterThan(0));
  });

  test('adblock rules with options, and exceptions', () {
    const text = '''
||ads.one.com^\$important
||pop.two.com^\$popup
||only.some.com^\$domain=x.com
||img.three.com^\$image
@@||cdn.ads.one.com^
@@||allowed.com^|
''';
    expect(parseBlockList(text), {'ads.one.com', 'pop.two.com'});
    expect(parseAllowList(text), {'cdn.ads.one.com'});
  });

  test('a window counts as yours only if it goes to the link you just clicked', () {
    expect(openedByYourClick('https://a.com/page', ['https://a.com/page', 200]), isTrue);
    expect(openedByYourClick('https://a.com/page', ['https://a.com/page/#top', 200]), isTrue);
    expect(openedByYourClick('https://ads.com/x', ['https://a.com/page', 200]), isFalse);
    expect(openedByYourClick('https://ads.com/x', ['', 200]), isFalse);
    expect(openedByYourClick('https://a.com/page', ['https://a.com/page', 9000]), isFalse);
    expect(openedByYourClick('https://a.com/page', null), isFalse);
  });

  test('built-in list catches pop-under networks', () {
    App.settings.adBlock = true;
    for (final h in ['syndication.exosrv.com', 'a.realsrv.com', 'ads.trafficjunky.net', 's.magsrv.com']) {
      expect(AdBlocker.instance.blocks(h), isTrue, reason: h);
    }
    expect(AdBlocker.instance.blocks('syndication.exosrv.com'), isTrue);
  });
}

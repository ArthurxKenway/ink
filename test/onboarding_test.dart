import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';
import 'package:ink/screens/onboarding_screen.dart';

class _MemKv implements KvBackend {
  final m = <String, String>{};
  @override
  String? get location => null;
  @override
  Future<String?> read(String name) async => m[name];
  @override
  Future<void> write(String name, String content) async => m[name] = content;
  @override
  Future<void> delete(String name) async => m.remove(name);
  @override
  Future<List<String>> list(String prefix) async => m.keys.where((k) => k.startsWith('$prefix/')).toList();
}

void main() {
  test('names are trimmed, tidied and capped', () {
    expect(cleanName('  Hassan  '), 'Hassan');
    expect(cleanName('Hassan   Aziz'), 'Hassan Aziz');
    expect(cleanName('   '), isNull);
    expect(cleanName('x' * 60)!.length, maxNameLength);
  });

  test('a new install starts the welcome screens; older installs skip them', () async {
    final fresh = Settings(Store(_MemKv()));
    await fresh.load();
    expect(fresh.onboarded, isFalse);

    final kv = _MemKv()..m['settings'] = '{"dns": "cloudflare"}';
    final old = Settings(Store(kv));
    await old.load();
    expect(old.onboarded, isTrue);
  });

  test('name and onboarded are saved', () async {
    final kv = _MemKv();
    final store = Store(kv);
    Settings(store).update((s) => s
      ..userName = 'Hassan'
      ..onboarded = true);
    await store.flush();
    final again = Settings(Store(kv));
    await again.load();
    expect(again.userName, 'Hassan');
    expect(again.onboarded, isTrue);
  });
}

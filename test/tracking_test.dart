import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/mal.dart';
import 'package:ink/core/models.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';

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

const _xml = '''<?xml version="1.0" encoding="UTF-8" ?>
<myanimelist>
  <myinfo><user_export_type>1</user_export_type></myinfo>
  <anime>
    <series_animedb_id>1</series_animedb_id>
    <series_title><![CDATA[Cowboy Bebop]]></series_title>
    <series_type>TV</series_type>
    <series_episodes>26</series_episodes>
    <my_watched_episodes>26</my_watched_episodes>
    <my_start_date>2020-01-02</my_start_date>
    <my_finish_date>0000-00-00</my_finish_date>
    <my_score>9</my_score>
    <my_status>Completed</my_status>
    <my_comments><![CDATA[space & jazz]]></my_comments>
    <my_times_watched>1</my_times_watched>
    <my_rewatching>0</my_rewatching>
  </anime>
  <anime>
    <series_animedb_id>20</series_animedb_id>
    <series_title><![CDATA[Naruto]]></series_title>
    <series_episodes>220</series_episodes>
    <my_watched_episodes>12</my_watched_episodes>
    <my_score>0</my_score>
    <my_status>On-Hold</my_status>
  </anime>
  <manga>
    <manga_mangadb_id>2</manga_mangadb_id>
    <manga_title><![CDATA[Berserk]]></manga_title>
    <manga_type>Manga</manga_type>
    <my_status>Reading</my_status>
  </manga>
</myanimelist>''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('MAL export parses into list rows', () {
    final (rows, skipped) = Mal.parse(_xml);
    expect(rows.length, 2);
    expect(skipped, 1);
    final b = rows.first;
    expect(b.title, 'Cowboy Bebop');
    expect(b.status, ListStatus.completed);
    expect(b.score, 9);
    expect(b.done, 26);
    expect(b.started, DateTime(2020, 1, 2));
    expect(b.finished, isNull);
    expect(b.notes, 'space & jazz');
    expect(rows[1].status, ListStatus.paused);
    expect(rows[1].score, isNull);
  });

  test('import adds list-only titles; export round-trips', () {
    final lib = Library(Store(_MemKv()));
    final r = Mal.import(lib, _xml);
    expect(r.added, 2);
    final all = lib.all();
    expect(all.length, 2);
    final bebop = all.firstWhere((i) => i.entry.title == 'Cowboy Bebop');
    expect(bebop.entry.isListOnly, isTrue);
    expect(bebop.listStatus, ListStatus.completed);
    expect(bebop.doneCount, 26);
    expect(bebop.totalCount, 26);
    expect(bebop.tracking.malId, 1);

    final out = Mal.export(all, MediaKind.anime);
    final (again, _) = Mal.parse(out);
    expect(again.map((x) => x.title), containsAll(['Cowboy Bebop', 'Naruto']));
    expect(again.firstWhere((x) => x.id == 20).done, 12);
  });

  test('adding the real title from a source adopts the imported record', () {
    final lib = Library(Store(_MemKv()));
    Mal.import(lib, _xml);
    final real = Entry(sourceId: 'ani:1', kind: MediaKind.anime, path: '/bebop', title: 'Cowboy Bebop!');
    lib.setInLibrary(real, true);
    final all = lib.all();
    expect(all.length, 2);
    final it = all.firstWhere((i) => i.entry.sourceId == 'ani:1');
    expect(it.tracking.score, 9);
    expect(it.listStatus, ListStatus.completed);
    expect(all.where((i) => i.entry.isListOnly).length, 1);
  });

  test('watching moves the status along', () {
    final lib = Library(Store(_MemKv()));
    final e = Entry(sourceId: 'ani:1', kind: MediaKind.anime, path: '/x', title: 'X', status: EntryStatus.completed);
    final units = [Unit(path: 'a', name: 'Ep 1'), Unit(path: 'b', name: 'Ep 2')];
    lib.editTracking(e, (t) => t.status = ListStatus.planned);
    lib.markOpened(e, units.first, units);
    expect(lib[e.key]!.listStatus, ListStatus.current);
    expect(lib[e.key]!.tracking.startedAt, isNotNull);
    lib.markRead(e, units, true);
    expect(lib[e.key]!.listStatus, ListStatus.completed);
    expect(lib[e.key]!.tracking.finishedAt, isNotNull);
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ink/core/models.dart';
import 'package:ink/core/services.dart';
import 'package:ink/core/store.dart';
import 'package:ink/platform/contracts.dart';
import 'package:ink/screens/player_options.dart';
import 'package:ink/theme/ink_theme.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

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

/// The player panel with a real mpv: picking subtitles, quality and speed.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('player options switch subtitles, quality and speed', (tester) async {
    MediaKit.ensureInitialized();
    App.store = Store(_Kv());
    final dir = await Directory.systemTemp.createTemp('ink-subs');
    String srt(String name, String text) {
      final f = File('${dir.path}/$name.srt')..writeAsStringSync('1\n00:00:00,000 --> 00:01:00,000\n$text\n');
      return Uri.file(f.path).toString();
    }

    final hi = VideoStream(url: 'av://lavfi:testsrc=size=1280x720:rate=25', quality: '720p', subtitles: [
      MediaTrack(srt('en', 'Hello'), 'English'),
      MediaTrack(srt('es', 'Hola'), 'Spanish'),
    ]);
    const lo = VideoStream(url: 'av://lavfi:testsrc=size=640x360:rate=25', quality: '360p');
    final player = Player();
    final controller = VideoController(player);
    var stream = hi;
    await tester.runAsync(() => player.open(Media(hi.url)));
    await tester.runAsync(() => player.setSubtitleTrack(SubtitleTrack.uri(hi.subtitles.first.url, title: 'English')));

    late StateSetter rebuild;
    await tester.pumpWidget(MaterialApp(
      theme: buildInkTheme(InkType.look, palette: InkPalette.night),
      home: Scaffold(
        body: StatefulBuilder(builder: (context, set) {
          rebuild = set;
          return Row(children: [
            Expanded(child: Video(controller: controller, controls: NoVideoControls)),
            SizedBox(
              width: 320,
              child: PlayerOptions(
                player: player,
                streams: [hi, lo],
                stream: stream,
                onStream: (v) async {
                  rebuild(() => stream = v);
                  await player.open(Media(v.url));
                },
                onClose: () {},
              ),
            ),
          ]);
        }),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
      }
    }

    await settle();
    for (final t in ['QUALITY', '720p', '360p', 'SUBTITLES', 'Off', 'English', 'Spanish', 'Load a subtitle file…', 'SPEED', 'Normal']) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    expect(player.state.track.subtitle.title, 'English');

    await tester.tap(find.text('Spanish'));
    await settle();
    expect(player.state.track.subtitle.title, 'Spanish');
    expect(PlayerPrefs.instance.subtitle, 'Spanish');

    await tester.tap(find.text('Off'));
    await settle();
    expect(player.state.track.subtitle.id, 'no');

    await tester.tap(find.text('1.5x'));
    await settle();
    expect(player.state.rate, 1.5);

    await tester.tap(find.text('360p'));
    await settle();
    expect(stream, lo);
    expect(player.state.playlist.medias.single.uri, lo.url);

    // ignore: avoid_print
    print('PLAYER: tracks=${player.state.tracks.subtitle.map((t) => '${t.id}:${t.title}').toList()} rate=${player.state.rate} size=${player.state.width}x${player.state.height}');
    await tester.runAsync(player.dispose);
    await dir.delete(recursive: true);
  });
}

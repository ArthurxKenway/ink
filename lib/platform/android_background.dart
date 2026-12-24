import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_updater.dart';
import '../downloads/local_download_engine.dart';
import '../music/music_service.dart';
import 'android_native.dart';

/// Keeps Ink's notifications in step with what it's doing, which is also what
/// lets music and downloads carry on with Ink in the background.
class AndroidBackground {
  AndroidBackground(this.music, this.downloads) {
    if (!onAndroid) return;
    music.addListener(_music);
    // Seeking doesn't notify, so watch for the position jumping.
    music.position.addListener(_seeked);
    downloads.addListener(_downloads);
    AndroidNative.media.listen(_command);
  }

  final MusicService music;
  final LocalDownloadEngine downloads;
  bool _asked = false, _showing = false;
  String? _last;
  Duration _pos = Duration.zero;
  DateTime _at = DateTime.now();

  void _ask() {
    if (_asked) return;
    _asked = true;
    unawaited(AndroidNative.allow('notifications').catchError((Object _) => false));
  }

  void _seeked() {
    final now = DateTime.now();
    final expected = _pos + (music.playing ? now.difference(_at) * music.speed : Duration.zero);
    if ((music.position.value - expected).inMilliseconds.abs() > 1500) _music(force: true);
  }

  void _music({bool force = false}) {
    final t = music.current;
    if (t == null) {
      if (_showing) {
        _showing = false;
        _last = null;
        unawaited(AndroidNative.call<void>('mediaStop'));
      }
      return;
    }
    if (!music.playing && !music.loading && !_showing) return;
    final what = '${t.id}|${t.title}|${t.art}|${music.playing}|${music.loading}|${music.length.value.inSeconds}|${music.speed}';
    if (what == _last && !force) return;
    _last = what;
    _showing = true;
    _ask();
    _pos = music.position.value;
    _at = DateTime.now();
    unawaited(AndroidNative.call<void>('media', {
      'title': t.title,
      'artist': t.artist,
      'album': t.album,
      'art': t.art,
      'playing': music.playing,
      'loading': music.loading,
      'position': _pos.inMilliseconds,
      'duration': music.length.value.inMilliseconds,
      'speed': music.speed,
    }).catchError((Object _) {}));
  }

  Future<void> _command(({String command, Duration? to}) c) async {
    switch (c.command) {
      case 'play':
        if (!music.playing) await music.toggle();
      case 'pause':
        if (music.playing) await music.toggle();
      case 'next':
        await music.next();
      case 'previous':
        await music.previous();
      case 'seek':
        await music.seek(c.to!);
      case 'stop':
        if (music.playing) await music.toggle();
        _showing = false;
        _last = null;
        await AndroidNative.call<void>('mediaStop');
    }
  }

  int _active = 0;

  void _downloads() {
    final now = downloads.items.where((i) => i.running).toList();
    if (now.isEmpty && _active == 0) return;
    if (now.isNotEmpty) _ask();
    _active = now.length;
    final total = now.fold<int>(0, (n, i) => n + i.total), done = now.fold<int>(0, (n, i) => n + i.done);
    final speed = now.fold<int>(0, (n, i) => n + i.speed);
    unawaited(AndroidNative.call<void>('downloads', {
      'active': now.length,
      'text': now.isEmpty ? '' : '${now.length == 1 ? '${now.first.name}  ·  ' : ''}${sizeLabel(speed)}/s',
      'percent': total > 0 ? done * 100 ~/ total : -1,
    }).catchError((Object _) {}));
  }
}

/// Installs a downloaded update once you've left Ink for a minute. Android closes Ink for
/// it, so never while music, a download, or something you're reading or watching is open.
class AndroidUpdates with WidgetsBindingObserver {
  AndroidUpdates(this.updater, {required this.idle}) {
    WidgetsBinding.instance.addObserver(this);
    AndroidNative.installFailed.listen(updater.installFailed);
  }

  final AppUpdater updater;
  final bool Function() idle;
  Timer? _timer;

  static const wait = Duration(minutes: 1);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final left = DateTime.now();
      _timer?.cancel();
      _timer = Timer(wait, () {
        // Android freezes apps in the background; a timer that late means you're just coming back.
        if (DateTime.now().difference(left) > wait * 1.5 || !idle()) return;
        unawaited(updater.installInBackground());
      });
    } else if (state == AppLifecycleState.resumed) {
      _timer?.cancel();
      updater.resumed();
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:media_kit/media_kit.dart';

import '../core/services.dart';

/// What the music queue plays songs through. The app uses mpv (media_kit) with no
/// video output; tests use a fake.
abstract class AudioOut {
  Future<void> open(String url, Map<String, String> headers);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration to);

  /// 0 to 100.
  Future<void> setVolume(double v);

  /// mpv audio filters (equalizer, loudness); empty for none.
  Future<void> setFilters(String af);

  /// Playback speed (1 is normal); the pitch stays the same.
  Future<void> setSpeed(double speed);

  /// Sound outputs: (id, name). The first is "the system's default".
  Future<List<(String, String)>> devices();
  Future<void> setDevice(String id);
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;
  Stream<bool> get buffering;

  /// Fires when a song plays to its end.
  Stream<void> get finished;
  Stream<String> get errors;
  Future<void> dispose();
}

class MpvAudioOut implements AudioOut {
  // Created on first use: an mpv instance costs memory, and most launches never play music.
  late final Player _p = Player(configuration: const PlayerConfiguration(vo: 'null', title: 'Ink', bufferSize: 8 * 1024 * 1024));

  @override
  Future<void> open(String url, Map<String, String> headers) async {
    final native = _p.platform;
    if (!kIsWeb && native is NativePlayer) await (native as dynamic).setProperty('http-proxy', await App.mediaProxy(url));
    await _p.open(Media(url, httpHeaders: headers), play: true);
  }

  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> stop() => _p.stop();
  @override
  Future<void> seek(Duration to) => _p.seek(to);
  @override
  Future<void> setVolume(double v) => _p.setVolume(v);
  @override
  Future<void> setFilters(String af) async {
    final native = _p.platform;
    // Dynamic: the web build's NativePlayer has no setProperty.
    if (!kIsWeb && native is NativePlayer) await (native as dynamic).setProperty('af', af);
  }
  @override
  Future<void> setSpeed(double speed) => _p.setRate(speed);
  @override
  Future<List<(String, String)>> devices() async {
    var list = _p.state.audioDevices;
    if (list.length <= 1) {
      list = await _p.stream.audioDevices.firstWhere((l) => l.length > 1).timeout(const Duration(seconds: 2), onTimeout: () => _p.state.audioDevices);
    }
    return [
      for (final d in list) (d.name, d.name == 'auto' ? 'System default' : (d.description.isEmpty ? d.name : d.description)),
    ];
  }

  @override
  Future<void> setDevice(String id) async {
    final d = _p.state.audioDevices.where((d) => d.name == id).firstOrNull;
    await _p.setAudioDevice(d ?? AudioDevice.auto());
  }

  @override
  Stream<Duration> get position => _p.stream.position;
  @override
  Stream<Duration> get duration => _p.stream.duration;
  @override
  Stream<bool> get playing => _p.stream.playing;
  @override
  Stream<bool> get buffering => _p.stream.buffering;
  @override
  Stream<void> get finished => _p.stream.completed.where((c) => c);
  @override
  Stream<String> get errors => _p.stream.error;
  @override
  Future<void> dispose() => _p.dispose();
}

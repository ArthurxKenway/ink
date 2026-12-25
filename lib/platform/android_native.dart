import 'dart:async';

import 'package:flutter/services.dart';

import 'on_android_stub.dart' if (dart.library.io) 'on_android_io.dart';

export 'on_android_stub.dart' if (dart.library.io) 'on_android_io.dart';

/// Things Ink needs from Android itself. The other end is InkNative.kt.
/// Nothing here may be called when [onAndroid] is false.
class AndroidNative {
  AndroidNative._();
  static const _channel = MethodChannel('app.ink/native');

  /// Where Android unpacked the programs packed with the app.
  static String libs = '';

  /// The device's shared Download and Music folders.
  static String downloads = '/storage/emulated/0/Download', music = '/storage/emulated/0/Music';

  /// Android's trusted certificates in one file, for aria2.
  static String? certificates;
  static String version = '';
  static String cache = '';

  static final _bridgeLog = StreamController<String>.broadcast();
  static final _yt = StreamController<({int id, String? line, String? error})>.broadcast();
  static final _media = StreamController<({String command, Duration? to})>.broadcast();
  static final _web = StreamController<Map<Object?, Object?>>.broadcast();
  static final _links = StreamController<String>.broadcast();
  static final _installFailed = StreamController<String>.broadcast();
  static final _pcProgress = StreamController<double>.broadcast();

  static Stream<String> get bridgeLog => _bridgeLog.stream;

  /// What running yt-dlp calls print, by the id they were started with.
  static Stream<({int id, String? line, String? error})> get yt => _yt.stream;

  /// Buttons pressed in the notification, on the lock screen or on headphones.
  static Stream<({String command, Duration? to})> get media => _media.stream;
  static Stream<Map<Object?, Object?>> get web => _web.stream;
  static Stream<String> get links => _links.stream;

  /// Why Android turned an update of Ink down.
  static Stream<String> get installFailed => _installFailed.stream;

  /// How far unpacking the PC games engine is, 0 to 1.
  static Stream<double> get pcProgress => _pcProgress.stream;

  /// A web page is showing a video full screen.
  static bool webFullscreen = false;

  static Future<void> init() async {
    if (!onAndroid) return;
    _channel.setMethodCallHandler((c) async {
      final a = c.arguments;
      switch (c.method) {
        case 'bridgeLog':
          _bridgeLog.add('$a');
        case 'ytLine':
          _yt.add((id: (a as Map)['id'] as int, line: a['line'] as String, error: null));
        case 'ytErr':
          _yt.add((id: (a as Map)['id'] as int, line: null, error: a['text'] as String));
        case 'mediaCommand':
          _media.add((command: '$a', to: null));
        case 'mediaSeek':
          _media.add((command: 'seek', to: Duration(milliseconds: (a as num).toInt())));
        case 'webEvent':
          _web.add(a as Map);
        case 'webFullscreen':
          webFullscreen = a == true;
        case 'installFailed':
          _installFailed.add('$a');
        case 'pcProgress':
          _pcProgress.add((a as num).toDouble());
        case 'link':
          _links.add('$a');
      }
    });
    final i = await _channel.invokeMapMethod<String, Object?>('info') ?? const {};
    libs = i['libs'] as String? ?? '';
    downloads = i['downloads'] as String? ?? downloads;
    music = i['music'] as String? ?? music;
    certificates = i['certificates'] as String?;
    cache = i['cache'] as String? ?? '';
    version = i['version'] as String? ?? '';
  }

  static Future<T?> call<T>(String method, [Object? args]) => _channel.invokeMethod<T>(method, args);

  /// Links Ink was opened with, before anything listened to [links].
  static Future<List<String>> firstLinks() async => await _channel.invokeListMethod<String>('links') ?? const [];

  /// Asks for a permission the first time it's needed: `notifications`, `music`, `downloads` or
  /// `allFiles` (your folders, for PC games).
  static Future<bool> allow(String what) async => await call<bool>('allow', what) ?? false;

  /// Asks where to save a file and writes it. False when you cancel.
  static Future<bool> save(String name, Uint8List bytes) async => await call<bool>('save', {'name': name, 'bytes': bytes}) ?? false;

  /// Opens a file in the app for it, or the Downloads list for a folder.
  static Future<bool> open(String path) async => await call<bool>('open', path) ?? false;
}

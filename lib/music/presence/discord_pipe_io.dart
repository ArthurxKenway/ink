import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'discord_presence.dart';

final bool discordSupported = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
int get ownPid => pid;

/// Connects to Discord, if it's running.
Future<DiscordPipe?> openDiscord() async {
  if (Platform.isWindows) {
    for (var i = 0; i < 10; i++) {
      final p = _WinPipe.open('\\\\.\\pipe\\discord-ipc-$i');
      if (p != null) return p;
    }
    return null;
  }
  final env = Platform.environment;
  final base = env['XDG_RUNTIME_DIR'] ?? env['TMPDIR'] ?? env['TMP'] ?? env['TEMP'] ?? '/tmp';
  // Discord's own package, then the Flatpak and Snap ones, then Vesktop's Flatpak.
  for (final dir in [base, '$base/app/com.discordapp.Discord', '$base/snap.discord', '$base/.flatpak/dev.vencord.Vesktop/xdg-run']) {
    for (var i = 0; i < 10; i++) {
      final path = '$dir/discord-ipc-$i';
      if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) continue;
      try {
        return _SocketPipe(await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0, timeout: const Duration(seconds: 2)));
      } catch (_) {} // left behind by a Discord that has closed
    }
  }
  return null;
}

class _SocketPipe implements DiscordPipe {
  _SocketPipe(this._s) {
    unawaited(_s.done.then((_) {}, onError: (Object _) {}));
  }
  final Socket _s;
  @override
  Stream<Uint8List> get input => _s;
  @override
  void send(Uint8List bytes) => _s.add(bytes);
  @override
  void close() => _s.destroy();
}

/// A Windows named pipe. dart:io has none that can be read and written at once.
class _WinPipe implements DiscordPipe {
  _WinPipe._(this._handle) {
    // Looks for an answer instead of waiting on one, which would block writing.
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) => _read());
  }

  static final _k = DynamicLibrary.open('kernel32.dll');
  static final _create = _k.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
  static final _write = _k.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('WriteFile');
  static final _readFile = _k.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('ReadFile');
  static final _peek = _k.lookupFunction<Int32 Function(IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>),
      int Function(int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>)>('PeekNamedPipe');
  static final _closeHandle = _k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  static _WinPipe? open(String name) => using((a) {
        // Read and write, only if it exists.
        final h = _create(name.toNativeUtf16(allocator: a), 0xC0000000, 0, nullptr, 3, 0, 0);
        return h == -1 || h == 0 ? null : _WinPipe._(h);
      });

  int _handle;
  late final Timer _poll;
  final _in = StreamController<Uint8List>();
  @override
  Stream<Uint8List> get input => _in.stream;

  void _read() {
    if (_handle == 0) return;
    using((a) {
      final n = a<Uint32>();
      if (_peek(_handle, nullptr, 0, nullptr, n, nullptr) == 0) return close(); // Discord has closed
      if (n.value == 0) return;
      final size = n.value, buffer = a<Uint8>(size);
      if (_readFile(_handle, buffer, size, n, nullptr) == 0) return close();
      _in.add(Uint8List.fromList(buffer.asTypedList(n.value)));
    });
  }

  @override
  void send(Uint8List bytes) {
    if (_handle == 0) return;
    final ok = using((a) {
      final b = a<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
      return _write(_handle, b, bytes.length, a<Uint32>(), nullptr) != 0;
    });
    if (!ok) close();
  }

  @override
  void close() {
    if (_handle == 0) return;
    _closeHandle(_handle);
    _handle = 0;
    _poll.cancel();
    unawaited(_in.close());
  }
}

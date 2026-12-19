// Finding your own music files works where Ink can read the disk (not the web build).
export 'local_scan_stub.dart' if (dart.library.io) 'local_scan_io.dart';

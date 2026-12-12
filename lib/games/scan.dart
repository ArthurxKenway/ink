// Picks the Windows scanner or the web stand-in at compile time.
export 'scan_web.dart' if (dart.library.io) 'scan_io.dart';

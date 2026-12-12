// Picks the desktop (dart:io + QuickJS) or web-preview implementation at compile time.
export 'contracts.dart';
export 'platform_web.dart' if (dart.library.io) 'platform_io.dart';

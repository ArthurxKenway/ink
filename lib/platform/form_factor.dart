import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// True on Windows, macOS and Linux: Ink draws its own title bar and window
/// buttons there (window_manager). False on the web, Android and iOS.
final bool hasWindowChrome = !kIsWeb &&
    const {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux}.contains(defaultTargetPlatform);

/// Phones, and any window too narrow for the sidebar: navigation moves to the bottom.
bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < 720;

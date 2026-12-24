import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'android_native.dart';

/// A touch screen and no mouse: buttons that show on hover are always there, and
/// holding something opens its right-click menu.
bool touchUi = onAndroid || (kIsWeb && defaultTargetPlatform == TargetPlatform.android);

/// True on Windows, macOS and Linux: Ink draws its own title bar and window
/// buttons there (window_manager). False on the web, Android and iOS.
final bool hasWindowChrome = !kIsWeb &&
    const {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux}.contains(defaultTargetPlatform);

/// Phones, and any window too narrow for the sidebar: navigation moves to the bottom.
/// A phone held sideways is still a phone.
bool isCompact(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width < 720 || (touchUi && size.shortestSide < 600);
}

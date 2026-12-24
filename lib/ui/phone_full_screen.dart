import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/android_native.dart';

/// Phones stay upright, except where turning them helps: video and the readers.
/// Tablets turn freely.
void keepPhoneUpright() {
  if (!onAndroid) return;
  final view = PlatformDispatcher.instance.implicitView;
  final phone = view == null || view.physicalSize.shortestSide / view.devicePixelRatio < 600;
  SystemChrome.setPreferredOrientations(phone ? const [DeviceOrientation.portraitUp] : const []);
}

/// On Android: hides the status and navigation bars while [child] is open, and
/// turns the phone sideways for video. Does nothing anywhere else.
class PhoneFullScreen extends StatefulWidget {
  const PhoneFullScreen({super.key, required this.child, this.landscape = false, this.background = Colors.black});
  final Widget child;
  final bool landscape;

  /// Shown beside a camera cutout, where [child] doesn't go.
  final Color background;

  @override
  State<PhoneFullScreen> createState() => _PhoneFullScreenState();
}

class _PhoneFullScreenState extends State<PhoneFullScreen> {
  @override
  void initState() {
    super.initState();
    if (!onAndroid) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(widget.landscape ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const []);
  }

  @override
  void dispose() {
    if (onAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      keepPhoneUpright();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      onAndroid ? ColoredBox(color: widget.background, child: SafeArea(child: widget.child)) : widget.child;
}

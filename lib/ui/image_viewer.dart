import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'art.dart';

/// Opens a picture over everything, as large as it fits. Scroll or pinch to zoom,
/// drag to move; Esc, a click outside it or the close button to leave.
Future<void> showImageViewer(BuildContext context, String? src, {Map<String, String> headers = const {}, String? title}) async {
  final image = artProvider(src, headers: headers);
  if (image == null) return;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: .88),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => _Viewer(image: image, title: title),
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
    ),
  );
}

class _Viewer extends StatefulWidget {
  const _Viewer({required this.image, this.title});
  final ImageProvider image;
  final String? title;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  final _zoom = TransformationController();

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).maybePop();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: SafeArea(child: Stack(children: [
          // A click on the dark around the picture closes it.
          Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: close)),
          Positioned.fill(
            child: Padding(
              padding: MediaQuery.sizeOf(context).shortestSide < 600 ? const EdgeInsets.fromLTRB(12, 60, 12, 12) : const EdgeInsets.fromLTRB(40, 64, 40, 40),
              child: InteractiveViewer(
                transformationController: _zoom,
                minScale: 1,
                maxScale: 6,
                clipBehavior: Clip.none,
                child: Center(
                  child: GestureDetector(
                    // Double-click zooms in, or back out.
                    onDoubleTap: () => _zoom.value = _zoom.value.getMaxScaleOnAxis() > 1.01 ? Matrix4.identity() : (Matrix4.identity()..scaleByDouble(2.5, 2.5, 1, 1)),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image(
                        image: widget.image,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        loadingBuilder: (context, child, progress) => progress == null
                            ? child
                            : const SizedBox(width: 48, height: 48, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white54)),
                        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, size: 48, color: Colors.white38),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 16,
            left: 24,
            right: 80,
            child: Text(
              widget.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600, decoration: TextDecoration.none),
            ),
          ),
          Positioned(
            top: 10,
            right: 16,
            child: Material(
              color: Colors.white12,
              shape: const CircleBorder(),
              child: IconButton(tooltip: 'Close (Esc)', icon: const Icon(Icons.close_rounded, color: Colors.white), onPressed: close),
            ),
          ),
        ])),
      ),
    );
  }
}

/// Makes a picture open in [showImageViewer] when clicked.
class ViewableImage extends StatelessWidget {
  const ViewableImage({super.key, required this.src, this.headers = const {}, this.title, required this.child});
  final String? src;
  final Map<String, String> headers;
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (src == null || src!.isEmpty) return child;
    return MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(onTap: () => showImageViewer(context, src, headers: headers, title: title), child: child),
    );
  }
}

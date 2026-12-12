import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';

/// "Setting up your extensions & catalogs…" at the bottom of the window while
/// the first-launch setup adds addons, starts the engines and loads repositories.
/// It never blocks: everything stays usable underneath.
class SetupBanner extends StatelessWidget {
  const SetupBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final setup = App.firstRun;
    return ListenableBuilder(
      listenable: setup,
      builder: (context, _) {
        final p = context.ink;
        return Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: IgnorePointer(
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: !setup.busy
                    ? const SizedBox.shrink()
                    : Container(
                        key: const ValueKey('setup'),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: p.raised,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.hairline),
                          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: p.seal)),
                          const SizedBox(width: 10),
                          Text('Setting up your extensions & catalogs…', style: InkType.caption(p.ink)),
                        ]),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

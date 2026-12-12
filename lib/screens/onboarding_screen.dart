import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../core/services.dart';
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/brand.dart';
import '../ui/primitives.dart';
import '../ui/shell.dart' show Wordmark, WinButton;

/// The longest name Ink keeps.
const maxNameLength = 40;

/// A name as Ink keeps it: trimmed, inner spaces collapsed, at most [maxNameLength]
/// characters. Null when nothing is left.
String? cleanName(String raw) {
  final t = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return null;
  return t.length <= maxNameLength ? t : t.substring(0, maxNameLength).trimRight();
}

/// The first time Ink opens: a welcome, your name, and what's ready for you.
/// Everything else (sources, news, ad blocking) is already set up.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int step = 0;
  final name = TextEditingController(text: App.settings.userName ?? '');

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _next() => setState(() => step++);
  void _back() => setState(() => step--);

  void _saveName() {
    final n = cleanName(name.text);
    App.settings.update((s) => s.userName = n);
    _next();
  }

  void _finish() => App.settings.update((s) => s.onboarded = true);

  @override
  Widget build(BuildContext context) {
    final motion = App.settings.motion;
    final pages = [
      _Welcome(key: const ValueKey(0), onNext: _next),
      _Name(key: const ValueKey(1), controller: name, onNext: _saveName, onBack: _back),
      _Ready(key: const ValueKey(2), name: App.settings.userName, onDone: _finish, onBack: _back),
    ];
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CanvasBackdrop(
        child: Column(children: [
          _Bar(step: step, total: pages.length),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.xl),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: AnimatedSwitcher(
                    duration: Duration(milliseconds: motion ? 380 : 0),
                    reverseDuration: Duration(milliseconds: motion ? 120 : 0),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(a), child: child),
                    ),
                    child: pages[step],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: Gap.xl),
        ]),
      ),
    );
  }
}

/// The wordmark, where you are, and the window buttons. The empty parts move the window.
class _Bar extends StatelessWidget {
  const _Bar({required this.step, required this.total});
  final int step, total;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final row = SizedBox(
      height: 68,
      child: Row(children: [
        SizedBox(width: Gap.page),
        const Wordmark(size: 26),
        const Spacer(),
        for (var i = 0; i < total; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == step ? 22 : 7,
            height: 7,
            decoration: BoxDecoration(
              color: i <= step ? p.seal : p.inkFaint.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        const Spacer(),
        if (hasWindowChrome) ...[
          WinButton(icon: Icons.remove_rounded, onTap: () => windowManager.minimize()),
          WinButton(icon: Icons.close_rounded, onTap: () => windowManager.close(), danger: true),
        ] else
          SizedBox(width: Gap.page),
      ]),
    );
    if (!hasWindowChrome) return SafeArea(bottom: false, child: row);
    return Stack(children: [
      Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onPanStart: (_) => windowManager.startDragging())),
      row,
    ]);
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({super.key, required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
      TweenAnimationBuilder<double>(
        tween: Tween(begin: App.settings.motion ? 0 : 1, end: 1),
        duration: const Duration(milliseconds: 1400),
        curve: Curves.easeInOutCubic,
        builder: (context, v, _) => SizedBox(
          width: 150,
          height: 150,
          child: Stack(alignment: Alignment.center, children: [
            Enso(size: 150, progress: v, weight: 1.4, color: p.ink),
            Opacity(opacity: ((v - .7) / .3).clamp(0, 1), child: SealMark(size: 46, color: p.seal)),
          ]),
        ),
      ),
      const SizedBox(height: 34),
      Text('Welcome to Ink', textAlign: TextAlign.center, style: InkType.display(p.ink, size: 50).copyWith(fontWeight: FontWeight.w800, letterSpacing: -.8)),
      const SizedBox(height: 14),
      Text(
        'Anime, novels, movies, news and your games, with your whole list in one place. It’s all set up already.',
        textAlign: TextAlign.center,
        style: InkType.body(p.inkMuted).copyWith(fontSize: 17),
      ),
      const SizedBox(height: 36),
      InkButton(label: 'Get started', icon: Icons.arrow_forward_rounded, style: InkButtonStyle.primary, large: true, autofocus: true, onPressed: onNext),
    ]);
  }
}

class _Name extends StatefulWidget {
  const _Name({super.key, required this.controller, required this.onNext, required this.onBack});
  final TextEditingController controller;
  final VoidCallback onNext, onBack;
  @override
  State<_Name> createState() => _NameState();
}

class _NameState extends State<_Name> {
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    focus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _ok => cleanName(widget.controller.text) != null;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('What should Ink call you?', style: InkType.display(p.ink, size: 38).copyWith(fontWeight: FontWeight.w800, letterSpacing: -.5)),
      const SizedBox(height: 10),
      Text('Just a first name is fine. It stays on this device.', style: InkType.body(p.inkMuted).copyWith(fontSize: 15.5)),
      const SizedBox(height: 26),
      TextField(
        controller: widget.controller,
        focusNode: focus,
        textCapitalization: TextCapitalization.words,
        inputFormatters: [LengthLimitingTextInputFormatter(maxNameLength)],
        style: InkType.heading(p.ink, size: 24),
        cursorColor: p.seal,
        onSubmitted: (_) {
          if (_ok) widget.onNext();
        },
        decoration: InputDecoration(
          hintText: 'Your name',
          hintStyle: InkType.heading(p.inkFaint, size: 24),
          filled: true,
          fillColor: p.surface.withValues(alpha: .8),
          contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.hairline)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.ink, width: 2)),
        ),
      ),
      const SizedBox(height: 28),
      Row(children: [
        InkButton(label: 'Back', style: InkButtonStyle.ghost, onPressed: widget.onBack),
        const Spacer(),
        InkButton(label: 'Continue', icon: Icons.arrow_forward_rounded, style: InkButtonStyle.primary, large: true, onPressed: _ok ? widget.onNext : null),
      ]),
    ]);
  }
}

class _Ready extends StatelessWidget {
  const _Ready({super.key, required this.name, required this.onDone, required this.onBack});
  final String? name;
  final VoidCallback onDone, onBack;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final news = App.feeds.feeds.length;
    final places = [
      (Icons.explore_rounded, 'Browse', 'Find anime and novels from your sources, and add them to your list.'),
      (Icons.movie_rounded, 'Movies & TV', 'Catalogs and streams from your addons.'),
      (Icons.newspaper_rounded, 'News', news > 0 ? 'Stories from $news source${news == 1 ? '' : 's'}, read right in Ink.' : 'Stories from the sites you follow, read right in Ink.'),
      (Icons.public_rounded, 'Web', App.settings.adBlock ? 'A browser with tabs, and ads already blocked.' : 'A browser with tabs.'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(name == null ? 'You’re all set.' : 'You’re all set, $name.',
          style: InkType.display(p.ink, size: 38).copyWith(fontWeight: FontWeight.w800, letterSpacing: -.5)),
      const SizedBox(height: 10),
      Text('Here’s where things are. You can change anything later in Settings.', style: InkType.body(p.inkMuted).copyWith(fontSize: 15.5)),
      const SizedBox(height: 24),
      for (final (icon, title, about) in places)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: .7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.hairline),
            ),
            child: Row(children: [
              Icon(icon, size: 22, color: p.seal),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: InkType.title(p.ink)),
                  const SizedBox(height: 2),
                  Text(about, style: InkType.body(p.inkMuted)),
                ]),
              ),
            ]),
          ),
        ),
      const SizedBox(height: 20),
      Row(children: [
        InkButton(label: 'Back', style: InkButtonStyle.ghost, onPressed: onBack),
        const Spacer(),
        InkButton(label: 'Start using Ink', icon: Icons.arrow_forward_rounded, style: InkButtonStyle.primary, large: true, autofocus: true, onPressed: onDone),
      ]),
    ]);
  }
}

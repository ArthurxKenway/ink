import 'package:flutter/material.dart';

import '../core/services.dart';
import '../games/games.dart';
import '../platform/platform.dart' show pickImageFile;
import '../platform/form_factor.dart';
import '../theme/ink_theme.dart';
import '../ui/art.dart';
import '../ui/primitives.dart';

/// Opens the editor for a game's look: its name, background, cover, logo and colour.
/// Changes show on the page behind it as you make them.
Future<void> showGameLook(BuildContext context, Game game) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .45),
      builder: (_) => _GameLook(game: game),
    );

const _colours = [
  null, // green
  0xFF3D8BFF,
  0xFF8B5CF6,
  0xFFE94B7A,
  0xFFFF6A3D,
  0xFFF5B82E,
  0xFF22C3B5,
  0xFFE5E7EB,
];

class _GameLook extends StatefulWidget {
  const _GameLook({required this.game});
  final Game game;

  @override
  State<_GameLook> createState() => _GameLookState();
}

class _GameLookState extends State<_GameLook> {
  Game get g => widget.game;
  late final _name = TextEditingController(text: g.myName ?? '');

  void edit(void Function(Game g) f) {
    App.games.edit(g, f);
    setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick(void Function(Game g, String v) set) async {
    final path = await pickImageFile(folder: 'game-art');
    if (path != null) edit((g) => set(g, path));
  }

  Future<void> _link(String what, void Function(Game g, String v) set) async {
    final c = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$what from a link'),
        content: SizedBox(
          width: 440,
          child: InkTextField(controller: c, autofocus: true, hint: 'https://… (a .jpg, .png, .webp or .gif)', onSubmitted: (v) => Navigator.pop(context, v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Use it')),
        ],
      ),
    );
    final v = r?.trim() ?? '';
    if (v.startsWith('http://') || v.startsWith('https://')) edit((g) => set(g, v));
  }

  Widget _picture(String label, String help, String? mine, String? current, void Function(Game g, String? v) set, {BoxFit fit = BoxFit.cover, double ratio = 16 / 9}) {
    final p = context.ink;
    final small = isCompact(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: small ? 84 : 132,
            height: (small ? 84 : 132) / ratio,
            color: Colors.black26,
            child: ArtImage(sources: [current], fit: fit, cacheWidth: 320, fallback: Icon(Icons.image_outlined, color: p.inkFaint)),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(label, style: InkType.title(p.ink)),
              if (mine != null) ...[
                const SizedBox(width: 8),
                Text('yours', style: InkType.caption(p.seal)),
              ],
            ]),
            const SizedBox(height: 2),
            Text(help, style: InkType.caption(p.inkMuted)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              InkButton(label: 'Choose picture', icon: Icons.folder_open_rounded, dense: true, onPressed: () => _pick(set)),
              InkButton(label: 'From a link', icon: Icons.link_rounded, dense: true, style: InkButtonStyle.ghost, onPressed: () => _link(label, set)),
              if (mine != null) InkButton(label: 'Use Ink’s', dense: true, style: InkButtonStyle.ghost, onPressed: () => edit((g) => set(g, null))),
            ]),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    String where(double y) => y <= -.66 ? 'Top' : (y >= .66 ? 'Bottom' : (y.abs() < .2 ? 'Middle' : (y < 0 ? 'Upper' : 'Lower')));
    return Dialog(
      alignment: Alignment.centerRight,
      insetPadding: EdgeInsets.all(isCompact(context) ? 14 : 24),
      child: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 22, 14, 6),
            child: Row(children: [
              Expanded(child: Text('Customize ${g.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w700))),
              InkIconButton(icon: Icons.close_rounded, tooltip: 'Done', onPressed: () => Navigator.pop(context)),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(26, 10, 26, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Name', style: InkType.title(p.ink)),
                const SizedBox(height: 8),
                InkTextField(
                  controller: _name,
                  hint: g.name,
                  onSubmitted: (v) => edit((g) => g.myName = v.trim().isEmpty ? null : v.trim()),
                ),
                const SizedBox(height: 4),
                Text('Press Enter to keep it. Leave it empty for the game’s own name.', style: InkType.caption(p.inkFaint)),
                const SizedBox(height: 22),
                _picture('Background', 'Across the top of this page and behind Home. GIFs move.', g.myHero, g.heroArt ?? g.header, (g, v) => g.myHero = v),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    SizedBox(width: 110, child: Text('Show its', style: InkType.caption(p.inkMuted))),
                    Expanded(child: Slider(value: g.heroY, min: -1, max: 1, divisions: 8, activeColor: p.seal, onChanged: (v) => edit((g) => g.heroY = v))),
                    SizedBox(width: 56, child: Text(where(g.heroY), style: InkType.caption(p.ink))),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(children: [
                    SizedBox(width: 110, child: Text('Darker', style: InkType.caption(p.inkMuted))),
                    Expanded(child: Slider(value: g.dim, max: .8, divisions: 8, activeColor: p.seal, onChanged: (v) => edit((g) => g.dim = v))),
                    SizedBox(width: 56, child: Text('${(g.dim * 100).round()}%', style: InkType.caption(p.ink))),
                  ]),
                ),
                _picture('Cover', 'The tall picture in Games and Home.', g.myCover, g.coverArt, (g, v) => g.myCover = v, ratio: 2 / 3),
                _picture('Logo', 'Over the background. A see-through PNG looks best.', g.myLogo, g.logoArt, (g, v) => g.myLogo = v, fit: BoxFit.contain),
                Row(children: [
                  Expanded(child: Text('Show the name instead of the logo', style: InkType.label(p.ink))),
                  InkSwitch(value: g.textTitle, onChanged: (v) => edit((g) => g.textTitle = v)),
                ]),
                const SizedBox(height: 22),
                Text('Play button', style: InkType.title(p.ink)),
                const SizedBox(height: 10),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final c in _colours)
                    _Swatch(
                      color: Color(c ?? 0xFF3FBF5F),
                      selected: g.accent == c,
                      onTap: () => edit((g) => g.accent = c),
                    ),
                ]),
                const SizedBox(height: 10),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
            child: Row(children: [
              if (g.customized)
                InkButton(
                  label: 'Reset all',
                  style: InkButtonStyle.ghost,
                  onPressed: () {
                    _name.clear();
                    edit((g) => g.resetLook());
                  },
                ),
              const Spacer(),
              InkButton(
                label: 'Done',
                style: InkButtonStyle.primary,
                onPressed: () {
                  final v = _name.text.trim();
                  if (v != (g.myName ?? '')) App.games.edit(g, (g) => g.myName = v.isEmpty ? null : v);
                  Navigator.pop(context);
                },
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 18,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: selected ? p.ink : Colors.transparent, width: 2.5),
            boxShadow: h ? [BoxShadow(color: color.withValues(alpha: .5), blurRadius: 12)] : null,
          ),
          child: selected ? Icon(Icons.check_rounded, size: 18, color: color.computeLuminance() > .6 ? Colors.black : Colors.white) : null,
        ),
      ),
    );
  }
}

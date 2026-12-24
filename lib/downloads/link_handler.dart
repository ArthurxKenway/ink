import 'package:flutter/material.dart';

import '../core/services.dart';
import '../platform/android_native.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'link_handler_io.dart' if (dart.library.js_interop) 'link_handler_web.dart';

export 'link_handler_io.dart' if (dart.library.js_interop) 'link_handler_web.dart';

/// Settings → Downloads → Links from your browser.
class LinkHandlerSettings extends StatefulWidget {
  const LinkHandlerSettings({super.key});
  @override
  State<LinkHandlerSettings> createState() => _LinkHandlerSettingsState();
}

class _LinkHandlerSettingsState extends State<LinkHandlerSettings> {
  LinkStatus? status;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await linkStatus();
    if (mounted) setState(() => status = s);
  }

  Future<void> _turnOn() async {
    setState(() => busy = true);
    try {
      final created = await registerLinks();
      if (created) App.settings.update((s) => s.createdMagnetKey = true);
      await _refresh();
      if (mounted) toast(context, status?.magnetElsewhere == true ? 'ink:// links now open Ink. Choose Ink for magnet links in Windows’ Default apps.' : 'Links now open Ink.');
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _turnOff() async {
    setState(() => busy = true);
    await unregisterLinks(removeMagnetKey: App.settings.createdMagnetKey);
    App.settings.update((s) => s.createdMagnetKey = false);
    await _refresh();
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    if (onAndroid) {
      return Text(
        'Tap a magnet link or a .torrent file anywhere on your phone and pick Ink to download it here.',
        style: InkType.caption(p.inkFaint).copyWith(height: 1.4),
      );
    }
    if (!linkHandlerSupported) return const SizedBox.shrink();
    final s = status;
    final on = s != null && (s.ink || s.magnet);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Links from your browser', style: InkType.label(p.ink)),
      const SizedBox(height: 2),
      Text(
        'Clicking a magnet link, or an ink://download?url=… link, opens it in Ink and asks whether to download it. Only for your user account; turn it off any time.',
        style: InkType.caption(p.inkFaint).copyWith(height: 1.4),
      ),
      const SizedBox(height: Gap.sm),
      if (s != null) ...[
        Text(
          [
            'ink:// links: ${s.ink ? 'open Ink' : 'not set up'}',
            'magnet links: ${s.magnet ? 'open Ink' : s.magnetElsewhere ? 'open another app' : 'not set up'}',
          ].join('   ·   '),
          style: InkType.caption(p.inkMuted),
        ),
        const SizedBox(height: Gap.sm),
      ],
      Wrap(spacing: 8, runSpacing: 8, children: [
        InkButton(label: on ? 'Set up again' : 'Open links with Ink', busy: busy, dense: true, style: on ? InkButtonStyle.ghost : InkButtonStyle.primary, onPressed: _turnOn),
        if (s?.magnetElsewhere == true) InkButton(label: 'Choose Ink for magnet links…', dense: true, onPressed: () async {
          await openDefaultAppsSettings();
        }),
        if (on) InkButton(label: 'Stop opening links with Ink', dense: true, style: InkButtonStyle.ghost, onPressed: busy ? null : _turnOff),
        InkButton(label: 'Check again', dense: true, style: InkButtonStyle.ghost, onPressed: _refresh),
      ]),
      if (s?.magnetElsewhere == true) ...[
        const SizedBox(height: 6),
        Text('Windows lets only you change the default app for magnet links: in Default apps, choose “Choose default apps by protocol”, find MAGNET and pick Ink.',
            style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
      ],
    ]);
  }
}

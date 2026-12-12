import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'local_stream_engine.dart';
import 'stremio_addon_service.dart';

/// Settings: paste an addon's manifest URL, check it, install it; see and remove installed ones.
class AddonManager extends StatefulWidget {
  const AddonManager({super.key});
  @override
  State<AddonManager> createState() => _AddonManagerState();
}

class _AddonManagerState extends State<AddonManager> {
  final _c = TextEditingController();
  bool _checking = false;
  AddonManifest? _found;
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final url = _c.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _checking = true;
      _found = null;
      _error = null;
    });
    try {
      final m = await App.addons.fetchManifest(url);
      if (!mounted) return;
      setState(() => _found = m);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is InkException ? [e.message, ?e.hint].join(' ') : '$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _install() {
    final m = _found;
    if (m == null) return;
    final replacing = App.addons.addons.any((a) => a.id == m.id);
    App.addons.install(m);
    _c.clear();
    setState(() => _found = null);
    toast(context, replacing ? 'Updated ${m.name}' : 'Installed ${m.name}');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.addons,
      builder: (context, _) {
        final addons = App.addons.addons;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const EngineStatus(),
          const SizedBox(height: Gap.lg),
          Text('Installed', style: InkType.label(p.ink)),
          const SizedBox(height: Gap.sm),
          if (addons.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.sm),
              child: Text('None. Ink doesn’t come with any; add the ones you use.', style: InkType.caption(p.inkFaint)),
            ),
          for (final a in addons) _AddonRow(addon: a, onReconfigure: () => _c.text = '${a.baseUrl}/manifest.json'),
          const SizedBox(height: Gap.lg),
          const _DebridHelp(),
          const SizedBox(height: Gap.lg),
          Text('Add an addon', style: InkType.label(p.ink)),
          const SizedBox(height: Gap.sm),
          Row(children: [
            Expanded(
              child: InkTextField(
                controller: _c,
                mono: true,
                hint: 'https://…/manifest.json',
                onSubmitted: (_) => _check(),
              ),
            ),
            const SizedBox(width: Gap.sm),
            InkButton(label: 'Check', busy: _checking, onPressed: _check),
          ]),
          if (_error != null) ...[
            const SizedBox(height: Gap.sm),
            Text(_error!, style: InkType.caption(p.danger)),
          ],
          if (_found != null) ...[
            const SizedBox(height: Gap.md),
            _Preview(addon: _found!, onInstall: _install, onCancel: () => setState(() => _found = null)),
          ],
        ]);
      },
    );
  }
}

class _AddonRow extends StatelessWidget {
  const _AddonRow({required this.addon, required this.onReconfigure});
  final AddonManifest addon;
  final VoidCallback onReconfigure;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final a = addon;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(a.name, overflow: TextOverflow.ellipsis, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600))),
              const SizedBox(width: 8),
              Text('v${a.version}', style: InkType.numeric(p.inkFaint, size: 11.5)),
              if (!a.servesStreams) ...[
                const SizedBox(width: 8),
                Text('no streams', style: InkType.caption(p.inkFaint)),
              ],
            ]),
            const SizedBox(height: 2),
            Text(a.baseUrl, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.numeric(p.inkMuted, size: 11)),
          ]),
        ),
        if (a.configurable)
          InkButton(
            label: 'Configure',
            icon: Icons.tune_rounded,
            dense: true,
            style: InkButtonStyle.ghost,
            onPressed: () async {
              onReconfigure();
              final ok = await launchUrl(Uri.parse(a.configureUrl), mode: LaunchMode.externalApplication);
              if (context.mounted) {
                toast(context, ok ? 'Set it up in your browser, then paste the new manifest address below and press Check.' : 'Couldn’t open ${a.configureUrl}');
              }
            },
          ),
        InkIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Remove ${a.name}',
          size: 28,
          onPressed: () {
            App.addons.remove(a);
            toast(context, 'Removed ${a.name}', action: 'Undo', onAction: () => App.addons.install(a));
          },
        ),
      ]),
    );
  }
}

/// What the manifest says, before you install it.
class _Preview extends StatelessWidget {
  const _Preview({required this.addon, required this.onInstall, required this.onCancel});
  final AddonManifest addon;
  final VoidCallback onInstall;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final a = addon;
    final facts = [
      if (a.types.isNotEmpty) ('Types', a.types.join(', ')),
      ('Provides', a.resources.isEmpty ? 'nothing listed' : a.resources.map((r) => r.name).join(', ')),
      if (a.idPrefixes.isNotEmpty) ('IDs', a.idPrefixes.join(', ')),
      ('Address', a.baseUrl),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .05), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(a.name, style: InkType.heading(p.ink, size: 17).copyWith(fontWeight: FontWeight.w700))),
          Text('v${a.version}', style: InkType.numeric(p.inkFaint, size: 12)),
        ]),
        if (a.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(a.description, maxLines: 4, overflow: TextOverflow.ellipsis, style: InkType.caption(p.inkMuted)),
        ],
        const SizedBox(height: 10),
        for (final (k, v) in facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 72, child: Text(k, style: InkType.caption(p.inkFaint))),
              Expanded(child: Text(v, style: InkType.caption(p.ink.withValues(alpha: .85)))),
            ]),
          ),
        if (a.configurable) ...[
          const SizedBox(height: 6),
          Text('This addon has a setup page (for options such as a debrid service). You can open it from the installed list.', style: InkType.caption(p.inkFaint)),
        ],
        if (!a.servesStreams) ...[
          const SizedBox(height: 6),
          Text('This addon doesn’t provide streams, so it won’t show up in the stream picker.', style: InkType.caption(p.inkFaint)),
        ],
        const SizedBox(height: 12),
        Row(children: [
          InkButton(
            label: App.addons.addons.any((x) => x.id == a.id) ? 'Update' : 'Install',
            icon: Icons.download_done_rounded,
            style: InkButtonStyle.primary,
            autofocus: true,
            onPressed: onInstall,
          ),
          const SizedBox(width: 8),
          InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: onCancel),
        ]),
      ]),
    );
  }
}

/// How debrid services fit in: they're set up in the addon, not in Ink.
class _DebridHelp extends StatelessWidget {
  const _DebridHelp();

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final steps = [
      'Open the addon’s setup page (Configure, or the addon’s own website).',
      'Choose your debrid service and enter your API key there.',
      'Copy the manifest address it gives you, paste it below and press Check, then Update.',
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .04), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.hairline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.bolt_rounded, size: 18, color: p.inkMuted),
          const SizedBox(width: 6),
          Text('Using a debrid service', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 6),
        Text(
          'Debrid accounts (Real-Debrid, AllDebrid, Premiumize, TorBox and others) are set up inside the addon. '
          'Your key goes into the addon’s manifest address, and the addon then returns direct links that Ink plays.',
          style: InkType.caption(p.inkMuted).copyWith(height: 1.45),
        ),
        const SizedBox(height: 8),
        for (final (i, s) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 18, child: Text('${i + 1}.', style: InkType.numeric(p.inkMuted, size: 12))),
              Expanded(child: Text(s, style: InkType.caption(p.ink.withValues(alpha: .85)).copyWith(height: 1.4))),
            ]),
          ),
        const SizedBox(height: 4),
        Text('The address now contains your key: treat it like a password and don’t share it.', style: InkType.caption(p.inkFaint)),
      ]),
    );
  }
}

/// The built-in streaming engine: whether it runs, and a switch for it.
class EngineStatus extends StatelessWidget {
  const EngineStatus({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: Listenable.merge([App.engine, App.settings]),
      builder: (context, _) {
        final e = App.engine;
        final (Color dot, String status) = switch (e.state) {
          EngineState.running => (const Color(0xFF3DDC84), e.external ? 'Active · using the TorrServer already running on this computer' : 'Active${e.version != null ? ' · ${e.version}' : ''}'),
          EngineState.starting => (const Color(0xFFFFC145), 'Starting…'),
          EngineState.off => (p.inkFaint, 'Off'),
          EngineState.failed => (p.danger, e.error ?? 'Not running'),
          EngineState.missing => (p.inkFaint, 'Not included in this copy of Ink'),
        };
        final canToggle = e.state != EngineState.missing || App.settings.streamEngine == false;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .04), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.hairline)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Streaming engine', style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(status, maxLines: 2, overflow: TextOverflow.ellipsis, style: InkType.caption(e.state == EngineState.failed ? p.danger : p.inkMuted)),
                ]),
              ),
              if (e.state == EngineState.failed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkButton(label: 'Retry', dense: true, style: InkButtonStyle.ghost, onPressed: () => e.start()),
                ),
              if (canToggle && !e.external)
                InkSwitch(
                  value: App.settings.streamEngine,
                  onChanged: (v) {
                    App.settings.update((s) => s.streamEngine = v);
                    if (v) {
                      e.start();
                    } else {
                      e.stop(turnedOff: true);
                    }
                  },
                ),
            ]),
            const SizedBox(height: 8),
            Text(
              e.state == EngineState.missing
                  ? 'Plays torrent results from your addons. Put a TorrServer build in the “engine” folder next to Ink and restart Ink to use it.'
                  : 'Plays torrent results from your addons on this computer (127.0.0.1:${LocalStreamEngine.port}). It starts with Ink and stops when you close Ink.',
              style: InkType.caption(p.inkFaint).copyWith(height: 1.4),
            ),
          ]),
        );
      },
    );
  }
}

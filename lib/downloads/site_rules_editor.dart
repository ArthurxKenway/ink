import 'package:flutter/material.dart';

import '../core/services.dart';
import '../theme/ink_theme.dart';
import '../ui/primitives.dart';
import 'site_rules.dart';

/// Settings → Downloads → Site rules: Referer and User-Agent per site.
class SiteRulesEditor extends StatelessWidget {
  const SiteRulesEditor({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final rules = App.settings.siteRules;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Site rules', style: InkType.label(p.ink)),
          const SizedBox(height: 2),
          Text('Headers sent with every download from a site (and its subdomains), for hosts that check where a request comes from.',
              style: InkType.caption(p.inkFaint).copyWith(height: 1.4)),
          const SizedBox(height: Gap.sm),
          for (final (i, r) in rules.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.host, style: InkType.label(p.ink).copyWith(fontWeight: FontWeight.w600)),
                    Text(
                      [if ((r.referer ?? '').isNotEmpty) 'Referer: ${r.referer}', if ((r.userAgent ?? '').isNotEmpty) 'User-Agent: ${r.userAgent == browserUserAgent ? 'a browser’s' : r.userAgent}'].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: InkType.numeric(p.inkFaint, size: 11),
                    ),
                  ]),
                ),
                InkButton(label: 'Edit', dense: true, style: InkButtonStyle.ghost, onPressed: () => editSiteRule(context, r)),
                InkIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Remove',
                  size: 28,
                  onPressed: () {
                    App.settings.update((s) => s.siteRules = [...s.siteRules]..removeAt(i));
                    toast(context, 'Removed the rule for ${r.host}', action: 'Undo', onAction: () => App.settings.update((s) => s.siteRules = [...s.siteRules]..insert(i.clamp(0, s.siteRules.length), r)));
                  },
                ),
              ]),
            ),
          const SizedBox(height: Gap.sm),
          Align(alignment: Alignment.centerLeft, child: InkButton(label: 'Add a site rule', icon: Icons.add_rounded, dense: true, onPressed: () => editSiteRule(context, null))),
        ]);
      },
    );
  }
}

/// Adds a rule, or edits [rule].
Future<void> editSiteRule(BuildContext context, SiteRule? rule) async {
  final host = TextEditingController(text: rule?.host ?? ''), ref = TextEditingController(text: rule?.referer ?? ''), ua = TextEditingController(text: rule?.userAgent ?? '');
  // Not disposed: the dialog still shows its fields while it fades out.
  String? error;
  await showDialog<void>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, setState) {
        void save() {
          final h = SiteRule.hostOf(host.text);
          if (h == null) return setState(() => error = 'Type a site, like files.example.org');
          final r = SiteRule(host: h, referer: ref.text.trim().isEmpty ? null : ref.text.trim(), userAgent: ua.text.trim().isEmpty ? null : ua.text.trim());
          if (r.isEmpty) return setState(() => error = 'Fill in a Referer, a User-Agent or both.');
          App.settings.update((s) => s.siteRules = [for (final x in s.siteRules) if (x.host != h && x.host != rule?.host) x, r]);
          Navigator.pop(dialog);
        }

        return AlertDialog(
          title: Text(rule == null ? 'Add a site rule' : 'Edit the rule for ${rule.host}'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: host, autofocus: rule == null, decoration: InputDecoration(labelText: 'Site', hintText: 'files.example.org', errorText: error), onSubmitted: (_) => save()),
              const SizedBox(height: 6),
              TextField(controller: ref, decoration: const InputDecoration(labelText: 'Referer', hintText: 'https://example.org/'), onSubmitted: (_) => save()),
              const SizedBox(height: 6),
              TextField(
                controller: ua,
                decoration: InputDecoration(
                  labelText: 'User-Agent',
                  suffixIcon: TextButton(onPressed: () => ua.text = browserUserAgent, child: const Text('Use a browser’s')),
                ),
                onSubmitted: (_) => save(),
              ),
            ])),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
            FilledButton(onPressed: save, child: const Text('Save')),
          ],
        );
      },
    ),
  );
}

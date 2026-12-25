import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/form_factor.dart';
import '../core/models.dart';
import '../theme/ink_theme.dart';

/// Hover for the mouse, and focus for the keyboard and controller.
///
/// With [onTap] the widget joins focus traversal: arrows and the D-pad move to it, Enter and
/// the A button activate it, and while focused it is drawn as hovered with a bright ring round it.
class Hover extends StatefulWidget {
  const Hover({
    super.key,
    required this.builder,
    this.cursor = SystemMouseCursors.basic,
    this.onTap,
    this.onMenu,
    this.ring = 10,
    this.zoom = false,
    this.autofocus = false,
    this.focusNode,
    this.onFocus,
    this.onHover,
  });
  final Widget Function(BuildContext context, bool hovered) builder;

  /// Called when it gains focus, and when the pointer moves onto it unless [onHover] is given.
  final VoidCallback? onFocus;

  /// Called when the pointer moves onto it (instead of [onFocus]); false when it leaves.
  final ValueChanged<bool>? onHover;
  final MouseCursor cursor;

  /// Makes this focusable; called by Enter, Space or the A button.
  final VoidCallback? onTap;

  /// Called by the X button or the context-menu key, with the widget's bottom-left corner.
  final void Function(Offset at)? onMenu;

  /// Corner radius of the focus ring; null draws no ring.
  final double? ring;

  /// Grow slightly while focused (cover tiles).
  final bool zoom;
  final bool autofocus;
  final FocusNode? focusNode;
  @override
  State<Hover> createState() => _HoverState();
}

/// When focus last moved because of a key or the controller. Only then does a
/// newly focused tile scroll itself into view: focus also moves by itself (a
/// focused tile scrolled away and recycled hands focus back to an older one),
/// and following that would yank the page while you scroll with the mouse.
class NavInput {
  static DateTime _last = DateTime(2000);
  static bool _listening = false;

  static void mark() => _last = DateTime.now();
  static bool get recent => DateTime.now().difference(_last) < const Duration(milliseconds: 800);

  static void listen() {
    if (_listening) return;
    _listening = true;
    HardwareKeyboard.instance.addHandler((e) {
      if (e is KeyDownEvent || e is KeyRepeatEvent) mark();
      return false;
    });
  }
}

class _HoverState extends State<Hover> {
  bool _h = false;
  bool _f = false;

  @override
  void initState() {
    super.initState();
    NavInput.listen();
  }

  void _reveal() {
    if (!NavInput.recent) return;
    final ro = context.findRenderObject();
    if (ro == null) return;
    // Scroll only as far as needed to bring it fully into view.
    const d = Duration(milliseconds: 180);
    Scrollable.ensureVisible(context, duration: d, curve: Curves.easeOut, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    Scrollable.ensureVisible(context, duration: d, curve: Curves.easeOut, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  Offset _corner() {
    final box = context.findRenderObject() as RenderBox?;
    return box == null ? Offset.zero : box.localToGlobal(Offset(0, box.size.height));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) {
      return MouseRegion(
        cursor: widget.cursor,
        onEnter: (_) => setState(() => _h = true),
        onExit: (_) => setState(() => _h = false),
        child: widget.builder(context, _h),
      );
    }
    Widget child = widget.builder(context, _h || _f);
    if (widget.zoom) {
      child = AnimatedScale(scale: _f ? 1.06 : 1, duration: const Duration(milliseconds: 160), curve: Curves.easeOutCubic, child: child);
    }
    if (touchUi && widget.onMenu != null) {
      child = GestureDetector(onLongPressStart: (d) => widget.onMenu!(d.globalPosition), child: child);
    }
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: widget.cursor,
      onShowHoverHighlight: (v) {
        setState(() => _h = v);
        if (widget.onHover != null) {
          widget.onHover!(v);
        } else if (v) {
          widget.onFocus?.call();
        }
      },
      onShowFocusHighlight: (v) {
        setState(() => _f = v);
        if (v) {
          _reveal();
          widget.onFocus?.call();
        }
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap!();
          return null;
        }),
        if (widget.onMenu != null)
          MenuIntent: CallbackAction<MenuIntent>(onInvoke: (_) {
            widget.onMenu!(_corner());
            return null;
          }),
      },
      child: widget.ring == null ? child : FocusRing(on: _f, radius: widget.ring!, scale: widget.zoom ? 1.06 : 1, child: child),
    );
  }
}

/// A rounded option you can pick; filled when chosen. Works with mouse, keys and controller.
class ChoicePill extends StatelessWidget {
  const ChoicePill({super.key, required this.label, required this.selected, required this.onTap, this.count, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 99,
      cursor: SystemMouseCursors.click,
      builder: (context, h) {
        final fg = selected ? p.onStroke : (h ? p.ink : p.inkMuted);
        return GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? p.stroke : (h ? p.raised : p.surface.withValues(alpha: .75)),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: selected ? p.stroke : p.hairline),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
              Text(label, style: InkType.label(fg).copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text('$count', style: InkType.numeric(selected ? p.onStroke.withValues(alpha: .6) : p.inkFaint, size: 12)),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// "Open the options for this" (X button, context-menu key).
class MenuIntent extends Intent {
  const MenuIntent();
}

/// A bright outline with a soft accent glow, drawn just outside the child.
class FocusRing extends StatelessWidget {
  const FocusRing({super.key, required this.on, required this.child, this.radius = 10, this.scale = 1});
  final bool on;
  final Widget child;
  final double radius;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Stack(clipBehavior: Clip.none, fit: StackFit.passthrough, children: [
      child,
      Positioned(
        left: -4,
        top: -4,
        right: -4,
        bottom: -4,
        child: IgnorePointer(
          child: AnimatedScale(
            scale: on ? scale : 1,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: on ? 1 : 0,
              duration: const Duration(milliseconds: 140),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius + 4),
                  border: Border.all(color: p.ink, width: 3),
                  boxShadow: [BoxShadow(color: p.ink.withValues(alpha: .28), blurRadius: 22, blurStyle: BlurStyle.outer)],
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

enum InkButtonStyle { primary, secondary, ghost, danger }

/// The app's one button.
///
/// * primary: filled with the accent, white label. The one thing to do next.
/// * secondary: a translucent plate that brightens under the pointer.
/// * ghost: just the label; a faint plate appears under the pointer.
/// * danger: a red label; a faint red plate on hover.
class InkButton extends StatelessWidget {
  const InkButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.style = InkButtonStyle.secondary,
    this.busy = false,
    this.dense = false,
    this.large = false,
    this.leading,
    this.autofocus = false,
  });

  final bool autofocus;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final InkButtonStyle style;
  final bool busy;
  final bool dense;

  /// The big call to action on a hero (Play, Resume).
  final bool large;

  /// Drawn instead of [icon].
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final enabled = onPressed != null && !busy;
    final height = large ? 52.0 : (dense ? 30.0 : 40.0);
    final radius = large ? 12.0 : (dense ? 8.0 : 10.0);
    return Hover(
      onTap: enabled ? onPressed : null,
      autofocus: autofocus,
      ring: radius,
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      builder: (context, h0) {
        final h = h0 && enabled;
        final (Color bg, Color fg) = switch (style) {
          InkButtonStyle.primary => (h ? Color.lerp(p.seal, Colors.white, .14)! : p.seal, Colors.white),
          InkButtonStyle.secondary => (p.ink.withValues(alpha: h ? .2 : .1), p.ink),
          InkButtonStyle.ghost => (p.ink.withValues(alpha: h ? .1 : 0), h ? p.ink : p.inkMuted),
          InkButtonStyle.danger => (p.danger.withValues(alpha: h ? .16 : 0), p.danger),
        };
        final iconSize = large ? 24.0 : (dense ? 15.0 : 18.0);
        return Opacity(
          opacity: enabled || busy ? 1 : .4,
          child: GestureDetector(
            onTap: enabled ? onPressed : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              height: height,
              padding: EdgeInsets.symmetric(horizontal: large ? 28 : (dense ? 12 : 16)),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(radius),
                boxShadow: style == InkButtonStyle.primary && enabled
                    ? [BoxShadow(color: p.seal.withValues(alpha: h ? .45 : .25), blurRadius: h ? 24 : 14, offset: const Offset(0, 6))]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    Padding(
                      padding: const EdgeInsets.only(right: 9),
                      child: SizedBox(width: iconSize - 4, height: iconSize - 4, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
                    )
                  else if (leading != null)
                    Padding(padding: const EdgeInsets.only(right: 8), child: leading)
                  else if (icon != null)
                    Padding(padding: EdgeInsets.only(right: large ? 10 : 7), child: Icon(icon, size: iconSize, color: fg)),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: InkType.label(fg).copyWith(fontSize: large ? 18 : (dense ? 13 : 14.5), fontWeight: large ? FontWeight.w800 : FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A round icon button; a soft disc appears behind it under the pointer or focus.
class InkIconButton extends StatelessWidget {
  const InkIconButton({super.key, required this.icon, required this.tooltip, this.onPressed, this.active = false, this.size = 36, this.color});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final button = Hover(
      onTap: onPressed,
      ring: size / 2,
      cursor: onPressed != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      builder: (context, h) => GestureDetector(
        onTap: onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? p.sealSoft : p.ink.withValues(alpha: h && onPressed != null ? .12 : 0),
          ),
          child: Icon(icon, size: size * .52, color: active ? p.seal : (color ?? (onPressed == null ? p.inkFaint : (h ? p.ink : p.inkMuted)))),
        ),
      ),
    );
    return tooltip.isEmpty ? button : Tooltip(message: tooltip, child: button);
  }
}

/// A section heading, with an optional count and something on the right.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing, this.count});
  final String text;
  final int? count;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Row(
      children: [
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkType.heading(p.ink, size: 20).copyWith(fontWeight: FontWeight.w700)),
            ),
            if (count != null) ...[
              const SizedBox(width: 10),
              Text('$count', style: InkType.numeric(p.inkFaint, size: 14)),
            ],
          ]),
        ),
        ?trailing,
      ],
    );
  }
}

// Words as tabs: the chosen one bright with a bar beneath, counts beside.
class TextTabs<T> extends StatelessWidget {
  const TextTabs({super.key, required this.items, required this.value, required this.onChanged, this.counts});
  final Map<T, String> items;
  final T value;
  final ValueChanged<T> onChanged;
  final Map<T, int>? counts;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final e in items.entries)
          Hover(
            onTap: () => onChanged(e.key),
            ring: 8,
            cursor: SystemMouseCursors.click,
            builder: (context, h) {
              final sel = e.key == value;
              return GestureDetector(
                onTap: () => onChanged(e.key),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  decoration: BoxDecoration(
                    color: h && !sel ? Colors.white.withValues(alpha: .06) : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(e.value,
                              style: InkType.label(sel ? p.ink : (h ? p.ink : p.inkMuted))
                                  .copyWith(fontSize: 15, fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
                          if (counts?[e.key] != null) ...[
                            const SizedBox(width: 6),
                            Text('${counts![e.key]}', style: InkType.numeric(sel ? p.inkMuted : p.inkFaint, size: 12.5)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 7),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        height: 3,
                        width: sel ? 28 : 0,
                        decoration: BoxDecoration(color: p.seal, borderRadius: BorderRadius.circular(99)),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// One of a few: a dark track with the chosen option lifted out in white.
class Segmented<T> extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.value, required this.onChanged});
  final Map<T, String> items;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    // Large text on a small phone: shrink a little rather than run off the edge.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: p.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in items.entries)
            Hover(
              onTap: () => onChanged(e.key),
              ring: 99,
              cursor: SystemMouseCursors.click,
              builder: (context, h) {
                final sel = e.key == value;
                return GestureDetector(
                  onTap: () => onChanged(e.key),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: sel ? p.stroke : (h ? p.ink.withValues(alpha: .08) : Colors.transparent),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(e.value,
                        style: InkType.label(sel ? p.onStroke : (h ? p.ink : p.inkMuted))
                            .copyWith(fontSize: 13.5, fontWeight: sel ? FontWeight.w700 : FontWeight.w600)),
                  ),
                );
              },
            ),
        ],
      ),
      ),
    );
  }
}

class InkSearchField extends StatefulWidget {
  const InkSearchField({
    super.key,
    required this.hint,
    this.onSubmitted,
    this.onChanged,
    this.width = 280,
    this.autofocus = false,
    this.controller,
    this.focusNode,
  });
  final String hint;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final double width;
  final bool autofocus;
  final TextEditingController? controller;
  final FocusNode? focusNode;

  @override
  State<InkSearchField> createState() => _InkSearchFieldState();
}

/// A rounded, filled search box; a bright ring while you type in it.
class _InkSearchFieldState extends State<InkSearchField> {
  late final TextEditingController _c = widget.controller ?? TextEditingController();
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    _c.addListener(_changed);
  }

  @override
  void dispose() {
    _focus.removeListener(_changed);
    _c.removeListener(_changed);
    if (widget.focusNode == null) _focus.dispose();
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final on = _focus.hasFocus;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: widget.width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: on ? p.raised : p.surface.withValues(alpha: .8),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: on ? p.ink : p.hairline, width: on ? 2 : 1),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18, color: on ? p.ink : p.inkFaint),
          const SizedBox(width: 9),
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_c.text.isEmpty) return _focus.unfocus();
                  _c.clear();
                  widget.onChanged?.call('');
                },
              },
              child: TextField(
                controller: _c,
                focusNode: _focus,
                autofocus: widget.autofocus,
                style: InkType.label(p.ink).copyWith(fontSize: 14),
                cursorWidth: 1.5,
                cursorHeight: 18,
                cursorColor: p.seal,
                onSubmitted: widget.onSubmitted,
                onChanged: widget.onChanged,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: widget.hint,
                  hintStyle: InkType.label(p.inkFaint).copyWith(fontSize: 14),
                ),
              ),
            ),
          ),
          if (_c.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                _c.clear();
                widget.onChanged?.call('');
              },
              child: Icon(Icons.close_rounded, size: 16, color: p.inkMuted),
            ),
        ],
      ),
    );
  }
}

class InkTextField extends StatelessWidget {
  const InkTextField({super.key, required this.controller, this.hint, this.mono = false, this.onSubmitted, this.autofocus = false});
  final TextEditingController controller;
  final bool autofocus;
  final String? hint;
  final bool mono;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final style = mono ? InkType.code(p.ink, size: 12.5) : InkType.label(p.ink);
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.hairline));
    return TextField(
      controller: controller,
      autofocus: autofocus,
      style: style,
      cursorWidth: 1.5,
      cursorColor: p.seal,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: style.copyWith(color: p.inkFaint),
        filled: true,
        fillColor: p.surface.withValues(alpha: .8),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        enabledBorder: border,
        focusedBorder: border.copyWith(borderSide: BorderSide(color: p.ink, width: 2)),
      ),
    );
  }
}

/// A genre or tag: a small translucent pill.
class TagChip extends StatelessWidget {
  const TagChip(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: p.ink.withValues(alpha: .09), borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: InkType.label(p.inkMuted).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
  }
}

// Centered message for empty and error states: a brush circle, an italic line, a quiet body.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.title, this.body, this.action, this.icon, this.enso = true});
  final String title;
  final String? body;
  final Widget? action;
  final IconData? icon;

  /// Draw the brush circle above the title (empty states). Errors pass false.
  final bool enso;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null || enso) ...[
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), shape: BoxShape.circle),
                  child: Icon(icon ?? Icons.inbox_rounded, size: 28, color: p.ink.withValues(alpha: .75)),
                ),
                const SizedBox(height: Gap.xl),
              ],
              Text(title, textAlign: TextAlign.center, style: InkType.heading(p.ink, size: 24).copyWith(fontWeight: FontWeight.w700)),
              if (body != null) ...[
                const SizedBox(height: Gap.md),
                Text(body!, textAlign: TextAlign.center, style: InkType.body(p.inkMuted)),
              ],
              if (action != null) ...[const SizedBox(height: Gap.xl), action!],
            ],
          ),
        ),
      ),
    );
  }
}

class ErrorNotice extends StatelessWidget {
  const ErrorNotice({super.key, required this.error, this.onRetry, this.title = 'That didn’t load'});
  final Object error;
  final VoidCallback? onRetry;
  final String title;

  @override
  Widget build(BuildContext context) {
    final msg = error is InkException ? (error as InkException).message : error.toString();
    final hint = error is InkException ? (error as InkException).hint : null;
    return Notice(
      title: title,
      icon: Icons.error_outline_rounded,
      body: [msg, ?hint].join('\n\n'),
      action: onRetry == null ? null : InkButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: onRetry),
    );
  }
}

/// Page header: the screen's name in engraved capitals, an italic line beneath,
/// controls to the right.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.trailing, this.bottom, this.leading, this.onBack});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? bottom;
  final Widget? leading;

  /// Shows a small "Back" link above the title.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final narrow = MediaQuery.sizeOf(context).width < 720;
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.page, onBack == null ? (narrow ? 18 : 34) : 14, Gap.page, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onBack != null) ...[BackLink(onTap: onBack!), const SizedBox(height: 8)],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: Gap.md)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (narrow)
                      Text(
                        title.titleCaps,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: InkType.display(p.ink, size: title.length > 16 ? 25 : 34).copyWith(fontWeight: FontWeight.w800, height: 1.15),
                      )
                    else
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(title.titleCaps, style: InkType.display(p.ink, size: 40).copyWith(fontWeight: FontWeight.w800), maxLines: 1),
                      ),
                    if (!narrow || subtitle != null) SizedBox(height: narrow ? 6 : 10),
                    if (!narrow || subtitle != null) Text(subtitle ?? ' ', style: InkType.caption(p.inkMuted).copyWith(fontSize: 14)),
                  ],
                ),
              ),
              if (!narrow) ?trailing,
            ],
          ),
          // On a phone the page's actions drop below the title.
          if (narrow && trailing != null) ...[
            const SizedBox(height: Gap.md),
            // Buttons wrap instead, so none hides past the edge.
            if (trailing is HeaderTools || trailing is Wrap) trailing! else SingleChildScrollView(scrollDirection: Axis.horizontal, child: trailing),
          ],
          if (bottom != null) ...[SizedBox(height: narrow ? 18 : 26), bottom!],
        ],
      ),
    );
  }
}

/// A page header's controls in a row. On a phone they fill the width, the search
/// field taking whatever the others leave.
class HeaderTools extends StatelessWidget {
  const HeaderTools({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MediaQuery.sizeOf(context).width < 720
      ? Row(children: [for (final c in children) c is InkSearchField ? Expanded(child: c) : c])
      : Row(mainAxisSize: MainAxisSize.min, children: children);
}

/// "‹ Back" in small capitals, for pages opened on top of another.
class BackLink extends StatelessWidget {
  const BackLink({super.key, required this.onTap, this.label = 'Back', this.color});
  final VoidCallback onTap;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return Hover(
      onTap: onTap,
      ring: 99,
      cursor: SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 32,
          padding: const EdgeInsets.only(left: 6, right: 14),
          decoration: BoxDecoration(
            color: h ? Colors.white.withValues(alpha: .18) : Colors.black.withValues(alpha: .35),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: color ?? p.ink),
            const SizedBox(width: 2),
            Text(label, style: InkType.label(color ?? p.ink).copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

//// A thin progress bar in the accent colour.
class ProgressLine extends StatelessWidget {
  const ProgressLine(this.value, {super.key, this.height = 3, this.track});
  final double value;
  final double height;
  final Color? track;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final v = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: track ?? p.ink.withValues(alpha: .14)),
          FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: v, child: ColoredBox(color: p.seal)),
        ]),
      ),
    );
  }
}

// Placeholder while content loads: a slow breathing wash.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height, this.radius = 8});
  final double? width, height;
  final double radius;
  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    return AnimatedBuilder(
      animation: _a,
      builder: (context, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Color.lerp(p.surface, p.raised, Curves.easeInOut.transform(_a.value))!.withValues(alpha: .8),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

String relativeTime(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 7) return '${d.inDays}d ago';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[t.month - 1]} ${t.day}${t.year != DateTime.now().year ? ', ${t.year}' : ''}';
}

/// A short message at the bottom of the window. Pass [action] + [onAction] for Undo.
void toast(BuildContext context, String message, {String? action, VoidCallback? onAction}) {
  final p = context.ink;
  final room = MediaQuery.sizeOf(context).width - 24;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      width: room < 460 ? room : null,
      content: Row(children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: p.seal, shape: BoxShape.circle)),
        const SizedBox(width: 12),
        Expanded(child: Text(message)),
      ]),
      duration: Duration(seconds: action == null ? 3 : 6),
      action: action == null ? null : SnackBarAction(label: action, textColor: p.seal, onPressed: onAction ?? () {}),
    ));
}

/// Asks before something that can't be undone. Returns true if confirmed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool danger = true,
}) async {
  final r = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (context) {
      final p = context.ink;
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 26, 28, 22),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: InkType.heading(p.ink, size: 22).copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: Gap.md),
                    Text(body, style: InkType.body(p.inkMuted).copyWith(fontSize: 14.5)),
                  ]),
                ),
              ),
              const SizedBox(height: 26),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                InkButton(label: 'Cancel', style: InkButtonStyle.ghost, onPressed: () => Navigator.of(context).pop(false)),
                const SizedBox(width: Gap.sm),
                Flexible(
                  child: InkButton(
                    label: action,
                    autofocus: true,
                    style: danger ? InkButtonStyle.danger : InkButtonStyle.primary,
                    onPressed: () => Navigator.of(context).pop(true),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      );
    },
  );
  return r ?? false;
}

/// An on/off toggle. Reachable with the keyboard and controller like any control.
class InkSwitch extends StatelessWidget {
  const InkSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final p = context.ink;
    final tap = onChanged == null ? null : () => onChanged!(!value);
    return Hover(
      onTap: tap,
      ring: 13,
      cursor: onChanged == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      builder: (context, h) => GestureDetector(
        onTap: tap,
        child: Opacity(
          opacity: onChanged == null ? .4 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 46,
            height: 26,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? p.seal : p.ink.withValues(alpha: h ? .26 : .18),
              borderRadius: BorderRadius.circular(99),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 4, offset: const Offset(0, 1))],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

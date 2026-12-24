import 'dart:async';

import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;

TextStyle deskLineText({double size = 13, FontWeight? weight, Color? color}) =>
    sans(size,
        height: 20 / size, weight: weight, color: color ?? AppColors.fg1);

/// The heading over a group of lines in search or a side panel.
class DeskLineGroup extends StatelessWidget {
  const DeskLineGroup(this.text, {super.key, this.top = 0});
  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            child: Semantics(
                header: true,
                child: Text(text,
                    style: deskLineText(size: 12, color: AppColors.fg3))),
          ),
        ),
      );
}

/// One 32 high line. Keys stay with the list around it; [active] marks the
/// line Enter opens.
class DeskLine extends StatefulWidget {
  const DeskLine({
    super.key,
    required this.icon,
    required this.title,
    this.detail = '',
    this.active = false,
    this.chevron = false,
    this.spoken,
    required this.onTap,
    this.onHover,
  });

  final String icon;
  final String title;
  final String detail;
  final bool active;
  final bool chevron;
  final String? spoken;
  final VoidCallback onTap;
  final VoidCallback? onHover;

  @override
  State<DeskLine> createState() => _DeskLineState();
}

class _DeskLineState extends State<DeskLine> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final large = largeDesktopText(context);
    return Semantics(
      button: true,
      selected: w.active,
      label: w.spoken ??
          (w.detail.isEmpty ? w.title : '${w.title}, ${w.detail}'),
      onTap: w.onTap,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        onHover: w.onHover == null ? null : (_) => w.onHover!(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: w.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Stack(children: [
              Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                    color: w.active || _hover ? Desk.hoverFill : null,
                    borderRadius: BorderRadius.circular(6)),
                child: Row(children: [
                  AppIcon(w.icon, size: 16, color: AppColors.fg2),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(w.title,
                        maxLines: large ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: deskLineText()),
                  ),
                  if (w.detail.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(w.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: deskLineText(size: 12, color: AppColors.fg3)),
                    ),
                  ],
                  if (w.chevron) ...[
                    const SizedBox(width: 10),
                    AppIcon('chevron-right', size: 13, color: AppColors.fg1),
                  ],
                ]),
              ),
              if (w.active)
                Positioned(
                  left: 0,
                  top: 5,
                  bottom: 5,
                  width: 2,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: Desk.focusRing,
                          borderRadius: BorderRadius.circular(1))),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The small button at the end of a note, or under an empty list.
class DeskLineAct extends StatelessWidget {
  const DeskLineAct(this.label,
      {super.key, this.focused = false, required this.onTap});
  final String label;

  /// Enter presses it from the list around it.
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) =>
      ExcludeFocus(child: DeskAct(label, ringed: focused, onTap: onTap));
}

/// The same small button where the keyboard can stop on it.
class DeskAct extends StatelessWidget {
  const DeskAct(this.label,
      {super.key,
      this.primary = false,
      this.danger = false,
      this.ringed = false,
      this.autofocus = false,
      this.focusNode,
      required this.onTap});
  final String label;
  final bool primary;
  final bool danger;
  final bool ringed;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Null shows it waiting.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    final fill = primary ? AppColors.accent : Desk.tabSelected;
    final ink = primary
        ? AppColors.accentFg
        : danger
            ? AppColors.danger
            : AppColors.fg1;
    final press = DeskPress(
      label: label,
      enabled: on,
      focusNode: focusNode,
      onTap: onTap ?? () {},
      builder: (context, state) => Opacity(
        opacity: on ? 1 : 0.6,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
              color: state.hover
                  ? (primary ? fill.withValues(alpha: 0.88) : AppColors.surface3)
                  : fill,
              borderRadius: BorderRadius.circular(7)),
          foregroundDecoration:
              deskFocusRing(ringed || state.focus, 7, outside: true),
          child: Text(label, style: deskLineText(weight: W.label, color: ink)),
        ),
      ),
    );
    return autofocus ? _FocusFirst(child: press) : press;
  }
}

/// Puts the keyboard on [child] when it appears.
class _FocusFirst extends StatefulWidget {
  const _FocusFirst({required this.child});
  final Widget child;

  @override
  State<_FocusFirst> createState() => _FocusFirstState();
}

class _FocusFirstState extends State<_FocusFirst> {
  final _node = FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.traversalDescendants.firstOrNull?.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, child: widget.child);
}

/// A line the keyboard stops on by itself, for pages with no list around them.
class DeskLinkLine extends StatelessWidget {
  const DeskLinkLine({
    super.key,
    required this.icon,
    required this.title,
    this.detail = '',
    this.chevron = true,
    this.color,
    this.side = 6,
    this.maxLines = 1,
    this.focusNode,
    this.onTap,
  });

  final String icon;
  final String title;
  final String detail;
  final bool chevron;

  /// Tints the whole line: something here waits for the user.
  final Color? color;

  /// The gap outside the hover fill; the text sits 10 further in.
  final double side;
  final int maxLines;
  final FocusNode? focusNode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final large = largeDesktopText(context);
    final note = Text(detail,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: deskLineText(size: 12, color: AppColors.fg3));
    Widget line(bool lit, bool focus) => Stack(children: [
          Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            decoration: BoxDecoration(
                color: lit || focus ? Desk.hoverFill : null,
                borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              AppIcon(icon, size: 16, color: color ?? AppColors.fg2),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: large ? maxLines + 2 : maxLines,
                        overflow: TextOverflow.ellipsis,
                        style: deskLineText(color: color)),
                    if (large && detail.isNotEmpty) note,
                  ],
                ),
              ),
              if (!large && detail.isNotEmpty) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: note),
              ],
              if (chevron) ...[
                const SizedBox(width: 10),
                AppIcon('chevron-right',
                    size: 13, color: color ?? AppColors.fg1),
              ],
            ]),
          ),
          if (focus)
            Positioned(
              left: 0,
              top: 5,
              bottom: 5,
              width: 2,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: Desk.focusRing,
                      borderRadius: BorderRadius.circular(1))),
            ),
        ]);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side),
      child: onTap == null
          ? line(false, false)
          : DeskPress(
              label: detail.isEmpty ? title : '$title, $detail',
              focusNode: focusNode,
              onTap: onTap!,
              builder: (_, state) => line(state.hover, state.focus)),
    );
  }
}

/// A fact on a page: its name, then its value. 32 high.
class DeskFact extends StatelessWidget {
  const DeskFact(this.label, {super.key, this.value, this.child});
  final String label;
  final String? value;
  final Widget? child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final name = Text(label, style: deskLineText(color: AppColors.fg3));
          final said = child ?? Text(value!, style: deskLineText());
          if (largeDesktopText(context)) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [name, said]),
            );
          }
          final first = box.maxWidth * 0.34;
          return MergeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Row(children: [
                SizedBox(width: first < 160 ? first : 160, child: name),
                Expanded(child: said),
              ]),
            ),
          );
        },
      );
}

/// The small heading over a group of facts.
class DeskFactLabel extends StatelessWidget {
  const DeskFactLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 4),
        child: Semantics(
          header: true,
          child: Text(text,
              style: deskLineText(size: 12, color: AppColors.fg3)),
        ),
      );
}

/// Shows [child] once the wait is long enough to notice.
class DeskLate extends StatefulWidget {
  const DeskLate({super.key, required this.child});
  final Widget child;

  @override
  State<DeskLate> createState() => _DeskLateState();
}

class _DeskLateState extends State<DeskLate> {
  late final Timer _timer;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 200),
        () => setState(() => _shown = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.child : const SizedBox.shrink();
}

/// A sentence in place of lines, with what can be done about it.
class DeskLineNote extends StatelessWidget {
  const DeskLineNote(this.text,
      {super.key, this.leading, this.action, this.side = 16});
  final String text;
  final Widget? leading;
  final Widget? action;
  final double side;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: side, vertical: 8),
        child: Row(children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
              child: Text(text, style: deskLineText(color: AppColors.fg2))),
          if (action != null) ...[const SizedBox(width: 10), action!],
        ]),
      );
}

/// "Loading files", once the wait is long enough to notice.
class DeskLineLoading extends StatelessWidget {
  const DeskLineLoading(this.text, {super.key, this.side = 16});
  final String text;
  final double side;

  @override
  Widget build(BuildContext context) => DeskLineNote(text,
      side: side,
      leading: SizedBox.square(
        dimension: scaledChrome(context, 15),
        child: CircularProgressIndicator(
            value: reduceMotion(context) ? 0.75 : null,
            strokeWidth: 2,
            color: Desk.focusRing),
      ));
}

/// "Cmd ," from a key shown elsewhere as "⌘ ,".
String spokenKeys(String keys) => kMacOS
    ? keys
        .replaceAll('⌘', 'Cmd')
        .replaceAll('⇧', 'Shift')
        .replaceAll('⌥', 'Option')
        .replaceAll('⌃', 'Ctrl')
    : keys;

/// The icon for a file's row: code or words.
String fileLineIcon(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  return const {'', 'md', 'mdx', 'txt', 'rst', 'log', 'csv', 'pdf', 'doc'}
          .contains(ext)
      ? 'filetext'
      : 'filecode';
}

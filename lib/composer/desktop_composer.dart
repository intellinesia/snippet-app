import '../desk/reader/density.dart';
import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk/desk_regions.dart';
import '../desk/desk_tip.dart';
import '../desk/reader/reader_header.dart';
import '../desk_tokens.dart';
import '../platform.dart' show kMacOS;
import '../theme.dart';
import '../widgets.dart';
import '../tap_detector.dart';
import '../text_size.dart';
import '../app_activity.dart';
import 'composer_layout.dart';
import 'composer_wait_line.dart';

/// Desktop composer surfaces: one calm card, pinned cards above it. The phone
/// keeps the pill in composer_card.dart.
///
/// The raised s2 surface. Focus is carried by the text caret only; the card
/// never grows a focus ring.
const double _kCardRadius = 12;

BoxDecoration _cardDecoration({bool hairline = true, double? radius}) =>
    BoxDecoration(
      color: AppColors.surface1,
      borderRadius: BorderRadius.circular(R.of(radius ?? _kCardRadius)),
    );

String deskEffortLabel(String effort) => switch (effort) {
      'low' => 'Low',
      'medium' => 'Medium',
      'high' => 'High',
      'xhigh' => 'X-High',
      _ => effort,
    };

/// A 28-high hit target whose visible chip is the locked 26-high tonal plate.
class DeskTonalChip extends StatefulWidget {
  const DeskTonalChip({
    super.key,
    required this.child,
    required this.onTap,
    this.tooltip,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  State<DeskTonalChip> createState() => _DeskTonalChipState();
}

class _DeskTonalChipState extends State<DeskTonalChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    Widget w = MouseRegion(
      cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          height: scaledChrome(context, 28),
          child: Center(
            child: Container(
              height: scaledChrome(context, 26),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on && _hover ? AppColors.surface3 : Raised.fill,
                borderRadius: BorderRadius.circular(R.of(6)),
                border: Raised.border(),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip != null) w = Tooltip(message: widget.tooltip!, child: w);
    return w;
  }
}

/// Small hover-aware square or pill button used across the desktop cards.
class DeskButton extends StatefulWidget {
  const DeskButton({
    super.key,
    required this.child,
    required this.onTap,
    this.fill,
    this.hoverFill,
    this.size,
    this.height = 28,
    this.padding = EdgeInsets.zero,
    this.border,
    this.tooltip,
    this.radius,
    this.smooth = false,
    this.outlined = false,
  });

  final Widget child;

  /// Fade the fill between states (the composer's mic, send and stop).
  final bool smooth;

  /// A grey button, which shows its edge while it can be pressed.
  final bool outlined;

  /// Corner radius; null keeps the small default.
  final double? radius;
  final VoidCallback? onTap;
  final Color? fill;
  final Color? hoverFill;
  final double? size;
  final double height;
  final EdgeInsets padding;
  final BorderSide? border;
  final String? tooltip;

  @override
  State<DeskButton> createState() => _DeskButtonState();
}

class _DeskButtonState extends State<DeskButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    final base = widget.fill ?? Colors.transparent;
    // A wash on the Mac's glass, so a hovered control is never a patch.
    final bg = on && _hover ? (widget.hoverFill ?? Desk.raisedHover) : base;
    Widget w = MouseRegion(
      cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: widget.smooth ? Motion.fast : Duration.zero,
          curve: Motion.enter,
          width:
              widget.size == null ? null : scaledChrome(context, widget.size!),
          height: scaledChrome(context, widget.size ?? widget.height),
          padding: widget.padding,
          // A bare alignment would stretch a sizeless button to the full row.
          alignment: widget.size == null ? null : Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(widget.radius ?? R.of(6)),
            border: widget.border == null
                ? null
                : Border.fromBorderSide(widget.border!),
          ),
          foregroundDecoration: Desk.buttonOutline(
              widget.radius ?? R.of(6), on && widget.outlined),
          child: widget.size == null
              ? Align(widthFactor: 1, child: widget.child)
              : widget.child,
        ),
      ),
    );
    if (widget.tooltip case final tip?) {
      // Only an icon button has a fixed size; the others show their own words.
      w = widget.size == null
          ? Tooltip(message: tip, child: w)
          : IconName(tip, child: w);
    }
    return w;
  }
}

/// Bare icon button: 28px, muted icon.
class DeskIconButton extends StatelessWidget {
  const DeskIconButton(this.icon,
      {super.key,
      required this.tooltip,
      required this.onTap,
      this.size = 28,
      this.iconSize = 15,
      this.color});

  final String icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => DeskButton(
        size: size,
        tooltip: tooltip,
        onTap: onTap,
        child: AppIcon(icon, size: iconSize, color: color ?? AppColors.fg3),
      );
}

/// 28px square action in the quiet tonal language; state is the icon and
/// enabled/disabled ink, never a bright plate.
class DeskActionButton extends StatelessWidget {
  const DeskActionButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.on = true,
    this.soft = false,
    this.danger = false,
    this.busy = false,
  });

  final String icon;
  final VoidCallback? onTap;
  final String tooltip;
  final bool on;
  final bool soft;
  final bool danger;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color hoverFill;
    final Color ink;
    BorderSide? border;
    final enabled = onTap != null && (icon == 'mic' || on || soft || danger);
    if (icon == 'arrow-up' && !enabled && !busy) {
      // Nothing to send yet: a quiet grey button.
      fill = AppColors.surface3;
      hoverFill = AppColors.surface3;
      ink = AppColors.fg3;
    } else if (icon == 'arrow-up') {
      fill = AppColors.fg1;
      hoverFill = AppColors.fg1.withValues(alpha: 0.86);
      ink = AppColors.bg;
    } else if (icon == 'stop') {
      fill = AppColors.surface2;
      hoverFill = AppColors.surface3;
      ink = AppColors.fg1;
      border = BorderSide(color: AppColors.border2);
    } else if (icon == 'mic') {
      fill = AppColors.surface2;
      hoverFill = AppColors.surface3;
      ink = enabled ? AppColors.fg2 : AppColors.fgDisabled;
      border = BorderSide(color: AppColors.border);
    } else if (on || soft || danger) {
      fill = AppColors.surface3;
      hoverFill = AppColors.surface3.withValues(alpha: 0.85);
      ink = AppColors.fg1;
    } else {
      fill = AppColors.surface3;
      hoverFill = AppColors.surface3;
      ink = AppColors.fg3;
    }
    return DeskButton(
      smooth: true,
      size: 28,
      radius: 14,
      fill: fill,
      hoverFill: enabled ? hoverFill : fill,
      border: border,
      tooltip: tooltip,
      onTap: enabled ? onTap : null,
      // Mic, send and stop turn over with a short fade and scale.
      child: AnimatedSwitcher(
        duration: Motion.fast,
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.exit,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
              scale: Tween(begin: 0.7, end: 1.0).animate(a), child: child),
        ),
        child: KeyedSubtree(
          key: ValueKey(busy ? 'busy' : icon),
          child: busy
              ? Spinner(size: 13, color: ink)
              : AppIcon(icon, size: icon == 'stop' ? 12 : 14, color: ink),
        ),
      ),
    );
  }
}

/// Key cap, e.g. the Enter hint beside a label.
class DeskKbd extends StatelessWidget {
  const DeskKbd(this.label, {super.key, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        height: 16,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AppColors.lineStrong),
        ),
        child: Text(label, style: mono(10.5, color: color ?? AppColors.fg3)),
      );
}

/// Session metadata rendered under the desktop composer when a host supplies it.
class DeskComposerMeta extends InheritedWidget {
  const DeskComposerMeta({
    super.key,
    required super.child,
    this.machine = '',
    this.project = '',
    this.branch = '',
    this.online = false,
  });

  final String machine;
  final String project;
  final String branch;
  final bool online;

  bool get hasParts =>
      machine.trim().isNotEmpty ||
      project.trim().isNotEmpty ||
      branch.trim().isNotEmpty;

  static DeskComposerMeta? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeskComposerMeta>();

  @override
  bool updateShouldNotify(DeskComposerMeta old) =>
      machine != old.machine ||
      project != old.project ||
      branch != old.branch ||
      online != old.online;
}

/// Send, or Stop while a turn runs and nothing is typed.
class DeskSendButton extends StatelessWidget {
  const DeskSendButton({
    super.key,
    required this.onTap,
    this.stop = false,
    this.busy = false,
    this.steers = false,
  });

  final VoidCallback? onTap;
  final bool stop;
  final bool busy;

  /// Sending waits for the turn, unless the other shortcut is used.
  final bool steers;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        tooltip: busy
            ? 'Sending'
            : stop
                ? 'Stop'
                : steers
                    ? 'Queue with Enter \u00b7 Send now with '
                        '${kMacOS ? 'Cmd' : 'Ctrl'} Enter'
                    : 'Send',
        shortcut: stop && !busy ? deskShortcut('.') : null,
        onTap: busy ? null : onTap,
        radius: scaledChrome(context, 26) / 2,
        fill: AppColors.accent,
        hoverFill: AppColors.accent.withValues(alpha: 0.88),
        child: SizedBox.square(
          dimension: scaledChrome(context, 26),
          child: Stack(children: [
            Positioned.fill(
                child: ReaderPrimaryEdge(
                    radius: scaledChrome(context, 26) / 2)),
            Center(
              child: busy
                  ? Spinner(size: 13, color: AppColors.accentFg)
                  : AppIcon(stop ? 'stop' : 'arrow-up',
                      size: stop ? 12 : 15, color: AppColors.accentFg),
            ),
          ]),
        ),
      );
}

/// The desktop composer: one box with attach, the text, mic and send.
/// Attached [files] sit first inside it, and any [notes] above it.
class DeskComposerCard extends StatelessWidget {
  const DeskComposerCard({
    super.key,
    required this.field,
    required this.action,
    this.attach,
    this.model,
    this.mic,
    this.notes = const [],
    this.files,
  });

  final Widget field;
  final Widget action;
  final Widget? attach;

  /// The profile chip; [compact] when the box is too narrow for its name.
  final Widget Function(bool compact)? model;
  final Widget? mic;

  /// Things to know before sending: a full context, a cold cache, who gets it.
  final List<Widget> notes;

  /// What goes with the message, never on the same line as its text.
  final Widget? files;

  /// Half the height of one line of the box, so a lone line reads as a pill.
  static const double radius = 20;

  /// Flat: no outline and no shadow, the fill alone sets it apart.
  static BoxDecoration get surface => BoxDecoration(
        // On a light page a white box needs an outline; a grey one does not.
        // Over the Mac's glass the pill sits darker than the card behind it
        // (white in light), so it reads by fill alone.
        color: Desk.glass
            ? (Desk.light
                ? const Color(0xF7FFFFFF)
                : AppColors.windowChrome.withValues(alpha: 0.92))
            : Desk.light
                ? Desk.secondaryFill
                : AppColors.surface2,
        borderRadius: BorderRadius.circular(radius),
        // A slight edge, just visible: the pill holds its shape on any glass.
        border: Border.all(color: Desk.composerEdge),
      );

  static TextStyle get fieldStyle =>
      sans(15, height: 22 / 15, color: AppColors.fg1);

  static Color get hintColor => Desk.time;

  static InputDecoration decoration(String hint) => InputDecoration(
        isCollapsed: true,
        // Without it a lone line reports 48 as its natural height.
        isDense: true,
        contentPadding: EdgeInsets.zero,
        border: InputBorder.none,
        hintText: hint,
        hintMaxLines: 1,
        hintStyle: fieldStyle.copyWith(
            color: hintColor, overflow: TextOverflow.ellipsis),
      );

  @override
  Widget build(BuildContext context) {
    // One slim line: a 30 row inside 5 of padding makes a 40 pill.
    final line = scaledChrome(context, 30);
    Widget slot(Widget w) =>
        SizedBox(height: line, child: Center(widthFactor: 1, child: w));
    return DeskRegion(DeskPlace.composer, child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notes.isNotEmpty) ...[
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: notes,
          ),
          const SizedBox(height: 8),
        ],
        Container(
          key: const ValueKey('desk-composer'),
          constraints:
              BoxConstraints(maxHeight: ReaderBox.heightOf(context) * 0.4),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (files != null) ...[
                // Room for a line of words stays under a long list.
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: math.max(
                          0,
                          ReaderBox.heightOf(context) * 0.4 -
                              MediaQuery.textScalerOf(context).scale(64))),
                  child: files!,
                ),
                const SizedBox(height: 8),
              ],
              Flexible(
                child: LayoutBuilder(
                  builder: (context, box) => ComposerLayout(
                    line: MediaQuery.textScalerOf(context).scale(15) * 22 / 15,
                    row: line,
                    attach: attach == null ? null : slot(attach!),
                    field: field,
                    // The model sits on the line under the box, not in it.
                    controls: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (mic != null) ...[
                        slot(mic!),
                        const SizedBox(width: 4)
                      ],
                      slot(action),
                    ]),
                  ),
                ),
              ),
            ],
          ),
        ),
        DeskComposerLine(model: model),
      ],
    ));
  }
}

/// One quiet line under the composer, outside it: where the session works,
/// as computer, folder and branch. Only what the session really has; nothing
/// in chats that have no such place.
class DeskComposerLine extends StatelessWidget {
  const DeskComposerLine({super.key, this.model});

  /// The model and effort picker, at the line's right end.
  final Widget Function(bool compact)? model;

  @override
  Widget build(BuildContext context) {
    final meta = DeskComposerMeta.maybeOf(context);
    final hasPlace = meta != null && meta.hasParts;
    if (!hasPlace && model == null) return const SizedBox.shrink();
    final parts = [
      if (meta != null)
        for (final p in [meta.machine, meta.project, meta.branch])
          if (p.trim().isNotEmpty) p.trim(),
    ];
    final style = sans(12, height: 16 / 12, color: Desk.time);
    // The words start under the + in the box: its glyph's left edge is the
    // box's 1 of edge and 6 of padding, half the room its 30 slot leaves
    // round the 17pt icon, and the glyph's own side bearing (40 of 256).
    final icon = scaledChrome(context, 17);
    final plus =
        1 + 6 + (scaledChrome(context, 30) - icon) / 2 + icon * 40 / 256;
    // The place shortens first; the model keeps its name unless the line is
    // very narrow.
    return Padding(
      key: const ValueKey('desk-composer-line'),
      padding: EdgeInsets.fromLTRB(hasPlace ? plus : 18, 6, 0, 0),
      child: LayoutBuilder(
          builder: (context, box) => Row(children: [
        if (!hasPlace) const Spacer(),
        // No mark in the margin, and the line only speaks up when the
        // machine can't be reached.
        if (hasPlace)
          Expanded(
            child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: parts.join('  \u203a  ')),
                  if (!meta.online && meta.machine.trim().isNotEmpty)
                    TextSpan(
                        text: '  \u00b7  Offline',
                        style: TextStyle(color: AppColors.danger)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style),
          ),
        if (model != null) ...[
          const SizedBox(width: 8),
          model!(box.maxWidth <
              math.max(440, MediaQuery.textScalerOf(context).scale(320))),
        ],
      ])),
    );
  }
}

/// Model chip: provider mark, label and chevron, 28px.
class DeskModelChip extends StatelessWidget {
  const DeskModelChip(
      {super.key,
      this.icon,
      required this.label,
      required this.onTap,
      this.effort,
      this.compact = false,
      this.quiet = false});

  /// On the line under the composer: plain text at rest, a low, soft hover.
  final bool quiet;

  final String? icon;
  final String label;
  final String? effort;
  final VoidCallback onTap;

  /// Only the provider mark; the name moves to the tooltip.
  final bool compact;

  @override
  Widget build(BuildContext context) => DeskButton(
        onTap: onTap,
        tooltip: compact ? 'Inference profile: $label' : 'Inference profile',
        height: quiet ? 22 : 28,
        hoverFill: quiet ? Desk.hoverFill : null,
        // Tight: quiet, its text ends on the chat's right edge.
        padding: quiet && kTightChat
            ? const EdgeInsets.only(left: 6)
            : EdgeInsets.symmetric(horizontal: quiet ? 6 : 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if ((icon ?? '').isNotEmpty) ...[
            // Neutral: colour is status only.
            AppIcon(icon!, size: 12, color: AppColors.fg2),
            if (!compact) const SizedBox(width: 5),
          ],
          if (!compact)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, height: 16 / 12, color: AppColors.fg3)),
            ),
          if (!compact && (effort ?? '').trim().isNotEmpty) ...[
            const SizedBox(width: 5),
            Text(effort!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(12, height: 16 / 12, color: AppColors.fg3)),
          ],
          const SizedBox(width: 3),
          AppIcon('chevron-down', size: 11, color: AppColors.fg3),
        ]),
      );
}

/// Recipient chip above the text: tinted, with a clear button.
class DeskRecipientChip extends StatelessWidget {
  const DeskRecipientChip(
      {super.key,
      required this.leading,
      required this.label,
      required this.onTap,
      required this.onClear});

  final Widget leading;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: scaledChrome(context, 28),
        child: Stack(children: [
          // The chip is drawn 26 high inside its taller target.
          Positioned.fill(
            top: 1,
            bottom: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Raised.fill,
                borderRadius: BorderRadius.circular(R.of(6)),
                border: Raised.border(),
              ),
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                height: double.infinity,
                padding: const EdgeInsets.fromLTRB(6, 0, 2, 0),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  leading,
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(11,
                            weight: FontWeight.w500,
                            height: 15 / 11,
                            color: AppColors.fg2)),
                  ),
                ]),
              ),
            ),
            TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onClear,
              child: SizedBox(
                width: scaledChrome(context, 28),
                height: double.infinity,
                child:
                    Center(child: AppIcon('x', size: 11, color: AppColors.fg3)),
              ),
            ),
            const SizedBox(width: 4),
          ]),
        ]),
      );
}

/// One held message in [DeskQueueCard].
class DeskQueueEntry {
  const DeskQueueEntry({
    required this.label,
    required this.onSendNow,
    required this.onEdit,
    required this.onRemove,
    this.muted = false,
    this.lead,
    this.extra,
  });

  final String label;
  final bool muted;
  final Widget? lead;
  final Widget? extra;
  final VoidCallback onSendNow;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
}

/// Messages waiting for the turn to end, as open lines above the box.
class DeskQueueCard extends StatelessWidget {
  const DeskQueueCard({
    super.key,
    required this.entries,
    required this.onLeave,
    this.maxHeight = 176,
  });

  final List<DeskQueueEntry> entries;

  /// Esc, back to typing.
  final VoidCallback onLeave;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onLeave},
      child: Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 6),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            reverse: true,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in entries) _row(context, e),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, DeskQueueEntry e) {
    final line = scaledChrome(context, 32);
    Widget level(Widget w) =>
        SizedBox(height: line, child: Center(widthFactor: 1, child: w));
    return Semantics(
      container: true,
      label: 'Waiting to send',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        level(AppIcon('history', size: 14, color: AppColors.fg2)),
        const SizedBox(width: 8),
        if (e.lead != null) ...[level(e.lead!), const SizedBox(width: 6)],
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(e.label,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(13,
                    height: 20 / 13,
                    color: e.muted ? AppColors.fg2 : Desk.listText)),
          ),
        ),
        if (e.extra != null) ...[const SizedBox(width: 6), level(e.extra!)],
        const SizedBox(width: 8),
        level(DeskButton(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onTap: e.onSendNow,
          child: Text('Send now',
              style: sans(13, height: 20 / 13, color: AppColors.fg1)),
        )),
        level(ReaderIconButton('edit',
            tooltip: 'Edit queued message', onTap: e.onEdit, iconSize: 14)),
        level(ReaderIconButton('x',
            tooltip: 'Remove queued message', onTap: e.onRemove, iconSize: 14)),
      ]),
    );
  }
}

/// A voice note in the message box's place, on one line. Done puts it with the
/// message's files; a take that could not join them stays here to try again.
class DeskVoiceCard extends StatelessWidget {
  const DeskVoiceCard({
    super.key,
    required this.recording,
    required this.playing,
    required this.time,
    required this.wave,
    required this.onDiscard,
    required this.onPlay,
    required this.onDone,
    this.note = '',
    this.onSeek,
  });

  final bool recording;
  final bool playing;

  /// What has to happen before Done can work.
  final String note;
  final String time;
  final Widget wave;
  final VoidCallback onDiscard;
  final VoidCallback onPlay;
  final VoidCallback? onDone;

  final ValueChanged<double>? onSeek;

  Widget _track() {
    final bar = Center(child: SizedBox(height: 32, child: wave));
    final seek = onSeek;
    if (recording || seek == null) return bar;
    return LayoutBuilder(builder: (_, box) {
      void jump(Offset at) => seek((at.dx / box.maxWidth).clamp(0.0, 1.0));
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('voice-seek'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => jump(d.localPosition),
          onHorizontalDragUpdate: (d) => jump(d.localPosition),
          child: bar,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget action(String text, VoidCallback? tap, {bool primary = false}) =>
        DeskButton(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          fill: !primary
              ? null
              : tap == null
                  ? AppColors.surface3
                  : AppColors.accent,
          hoverFill: primary ? AppColors.accent.withValues(alpha: .88) : null,
          onTap: tap,
          child: Text(text,
              style: sans(13,
                  weight: W.label,
                  color: !primary
                      ? AppColors.fg1
                      : tap == null
                          ? AppColors.fg2
                          : AppColors.accentFg)),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note.isNotEmpty) ComposerWaitLine(icon: 'alert-circle', text: note),
        Container(
          key: const ValueKey('desk-voice'),
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.all(8),
          decoration: DeskComposerCard.surface,
          child: Row(children: [
            if (recording)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7),
                child: Semantics(
                    label: 'Recording a voice note',
                    child: AppIcon('mic', size: 18, color: AppColors.fg1)),
              )
            else
              ReaderIconButton(playing ? 'pause' : 'play',
                  tooltip: playing ? 'Pause' : 'Play', onTap: onPlay),
            const SizedBox(width: 4),
            Text(time,
                maxLines: 1,
                softWrap: false,
                style: sans(15,
                    height: 22 / 15, tabular: true, color: AppColors.fg1)),
            const SizedBox(width: 8),
            Expanded(child: _track()),
            const SizedBox(width: 8),
            action('Cancel', onDiscard),
            const SizedBox(width: 4),
            action('Done', onDone, primary: true),
          ]),
        ),
      ],
    );
  }
}

/// Frame for the cards pinned above the composer (approval, question).
class DeskPinCard extends StatelessWidget {
  const DeskPinCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.eyebrow,
    required this.children,
    this.trailing,
  });

  final String icon;
  final Color iconColor;
  final String eyebrow;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: _cardDecoration(hairline: false),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 20),
                  child: Row(children: [
                    AppIcon(icon, size: 14, color: AppColors.fg2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(eyebrow,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              sans(13, weight: W.label, color: AppColors.fg2)),
                    ),
                    if (trailing != null) trailing!,
                  ])),
            ),
            // The body scrolls inside the bar's height cap; the action bar stays put.
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final c in children)
                      if (c is! DeskPinBar) c,
                  ],
                ),
              ),
            ),
            for (final c in children)
              if (c is DeskPinBar) c,
          ],
        ),
      );
}

class DeskPinTitle extends StatelessWidget {
  const DeskPinTitle(this.title, {super.key, this.why});
  final String title;
  final String? why;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: sans(14, weight: FontWeight.w500, color: AppColors.fg1)),
            if (why != null && why!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(why!,
                    style: sans(13, height: 1.45, color: AppColors.fg2)),
              ),
          ],
        ),
      );
}

/// Bottom row of a pinned card: [left] fills, then buttons.
class DeskPinBar extends StatelessWidget {
  const DeskPinBar({super.key, this.left, required this.buttons});
  final Widget? left;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Row(children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            buttons[i],
          ],
          const SizedBox(width: 12),
          Expanded(
              child: Align(
                  alignment: Alignment.centerRight,
                  child: left ?? const SizedBox.shrink())),
        ]),
      );
}

enum DeskBtnKind { primary, outline, ghost }

/// 28px text button for pinned cards; [kbd] draws the key cap after the label.
class DeskTextButton extends StatelessWidget {
  const DeskTextButton(this.label,
      {super.key,
      required this.onTap,
      this.kind = DeskBtnKind.outline,
      this.kbd,
      this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final DeskBtnKind kind;
  final String? kbd;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final primary = kind == DeskBtnKind.primary;
    final ink = primary
        ? AppColors.bg
        : kind == DeskBtnKind.ghost
            ? AppColors.fg2
            : AppColors.fg1;
    return DeskButton(
      height: 32,
      onTap: busy ? null : onTap,
      fill: primary ? AppColors.fg1 : Colors.transparent,
      hoverFill: primary
          ? AppColors.fg1.withValues(alpha: 0.88)
          : AppColors.fg1.withValues(alpha: 0.06),
      border:
          kind == DeskBtnKind.outline ? BorderSide(color: AppColors.fg3) : null,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (busy) ...[Spinner(size: 12, color: ink), const SizedBox(width: 6)],
        Text(label,
            style: sans(12.5,
                weight: primary ? FontWeight.w500 : null, color: ink)),
        if (kbd != null) ...[
          const SizedBox(width: 6),
          DeskKbd(kbd!, color: primary ? AppColors.fg3 : null),
        ],
      ]),
    );
  }
}

/// Square checkbox with a label, for "Always allow ...".
class DeskCheck extends StatelessWidget {
  const DeskCheck(
      {super.key,
      required this.checked,
      required this.label,
      required this.onTap});
  final bool checked;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: checked ? AppColors.fg1 : Colors.transparent,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: checked ? AppColors.fg1 : AppColors.fg3, width: 1.5),
              ),
              child: checked
                  ? AppIcon('check', size: 10, color: AppColors.bg)
                  : null,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12.5, color: AppColors.fg3)),
            ),
          ]),
        ),
      );
}

/// Numbered answer row of the question card.
class DeskOption extends StatelessWidget {
  const DeskOption({
    super.key,
    required this.keyLabel,
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
    this.dashed = false,
    this.muted = false,
    this.icon,
  });

  final String keyLabel;
  final String label;
  final String? detail;
  final bool selected;
  final bool dashed;
  final bool muted;
  final String? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? AppColors.surface3 : Colors.transparent,
              borderRadius: BorderRadius.circular(R.of(8)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: scaledChrome(context, 20),
                height: scaledChrome(context, 20),
                margin: const EdgeInsets.only(top: 1),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? AppColors.fg1 : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                      color: selected ? AppColors.fg1 : AppColors.lineStrong),
                ),
                child: icon != null
                    ? AppIcon(icon!, size: 11, color: AppColors.fg3)
                    : Text(keyLabel,
                        style: mono(11,
                            color: selected ? AppColors.bg : AppColors.fg3)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: sans(13.5,
                            color: muted ? AppColors.fg3 : AppColors.fg1)),
                    if (detail != null && detail!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(detail!,
                            style: sans(12, color: AppColors.fg3)),
                      ),
                  ],
                ),
              ),
            ]),
          ),
        ),
      );
}

/// "1 of 2" with the progress dashes.
class DeskSteps extends StatelessWidget {
  const DeskSteps({super.key, required this.index, required this.total});
  final int index;
  final int total;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text('${index + 1} of $total', style: sans(12, color: AppColors.fg3)),
        const SizedBox(width: 8),
        for (var i = 0; i < total; i++)
          Container(
            width: 14,
            height: 3,
            margin: EdgeInsets.only(left: i == 0 ? 0 : 4),
            decoration: BoxDecoration(
              color: i == index ? AppColors.fg2 : AppColors.surface3,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ]);
}

/// True when a text field has the primary focus, so a global Enter does not
/// steal typing.
bool deskTypingFocused() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.widget is EditableText ||
      ctx.findAncestorWidgetOfExactType<EditableText>() != null;
}

String _deskRunningElapsed(DateTime? at) {
  if (at == null) return '';
  final d = DateTime.now().difference(at.toLocal());
  if (d.isNegative) return '';
  if (d.inMinutes < 1) return ' ${d.inSeconds}s';
  if (d.inHours < 1) return ' ${d.inMinutes}m';
  return ' ${d.inHours}h ${d.inMinutes % 60}m';
}

/// Quiet running status above the composer, with queued work counted at the right.
class DeskComposerRunningLine extends StatefulWidget {
  const DeskComposerRunningLine({
    super.key,
    this.startedAt,
    this.step,
    this.queued = 0,
  });

  final DateTime? startedAt;
  final String? step;
  final int queued;

  @override
  State<DeskComposerRunningLine> createState() =>
      _DeskComposerRunningLineState();
}

class _DeskComposerRunningLineState extends State<DeskComposerRunningLine> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(
        const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final step = (widget.step ?? '').trim();
    final label =
        'Running${_deskRunningElapsed(widget.startedAt)}${step.isEmpty ? '' : ' · $step'}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 22),
        child: Row(children: [
          SizedBox(
            width: 14,
            height: 14,
            child: Center(child: Spinner(size: 12, color: AppColors.fg3)),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(12,
                    height: 16 / 12, color: AppColors.fg2, tabular: true)),
          ),
          if (widget.queued > 0) ...[
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(minHeight: 22),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(R.of(6)),
              ),
              child: Text(
                widget.queued == 1 ? '1 queued' : '${widget.queued} queued',
                maxLines: 1,
                style: sans(11.5, height: 15 / 11.5, color: AppColors.fg2),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Running state in the control row: `Running 12s`. The header already names the agent.
class DeskRunningLabel extends StatefulWidget {
  const DeskRunningLabel({super.key, this.startedAt});

  final DateTime? startedAt;

  @override
  State<DeskRunningLabel> createState() => _DeskRunningLabelState();
}

class _DeskRunningLabelState extends State<DeskRunningLabel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(
        const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _elapsed => _deskRunningElapsed(widget.startedAt);

  @override
  Widget build(BuildContext context) => Text(
        'Running$_elapsed',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: sans(11, color: AppColors.fg3, tabular: true),
      );
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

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
    final bg = on && _hover ? (widget.hoverFill ?? AppColors.surface3) : base;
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
        radius: 10,
        fill: AppColors.accent,
        hoverFill: AppColors.accent.withValues(alpha: 0.88),
        child: SizedBox.square(
          dimension: scaledChrome(context, 36),
          child: Stack(children: [
            const Positioned.fill(child: ReaderPrimaryEdge()),
            Center(
              child: busy
                  ? Spinner(size: 15, color: AppColors.accentFg)
                  : AppIcon(stop ? 'stop' : 'arrow-up',
                      size: stop ? 15 : 18, color: AppColors.accentFg),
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
    final line = scaledChrome(context, 36);
    Widget slot(Widget w) =>
        SizedBox(height: line, child: Center(widthFactor: 1, child: w));
    return Column(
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
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Desk.light ? AppColors.surface1 : AppColors.surface2,
            borderRadius: BorderRadius.circular(15),
            boxShadow: [
              ...Desk.composerShadow,
              BoxShadow(color: AppColors.border2, spreadRadius: 1),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (files != null) ...[files!, const SizedBox(height: 8)],
              Flexible(
                child: LayoutBuilder(
                  builder: (context, box) => ComposerLayout(
                    line: MediaQuery.textScalerOf(context).scale(15) * 22 / 15,
                    row: line,
                    attach: attach == null ? null : slot(attach!),
                    field: field,
                    controls: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (model != null) ...[
                        slot(model!(box.maxWidth <
                            math.max(
                                440,
                                MediaQuery.textScalerOf(context)
                                    .scale(320)))),
                        const SizedBox(width: 4),
                      ],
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
      ],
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
      this.compact = false});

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
        padding: const EdgeInsets.symmetric(horizontal: 4),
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

/// Held messages above the composer: header with Clear / Send all now, then
/// one soft row per message with send now, edit and remove.
class DeskQueueCard extends StatelessWidget {
  const DeskQueueCard({
    super.key,
    required this.entries,
    required this.onClear,
    required this.onSendAll,
    this.maxHeight = 176,
  });

  final List<DeskQueueEntry> entries;
  final VoidCallback onClear;
  final VoidCallback onSendAll;
  final double maxHeight;

  // One compact s1 strip: a single summary line only when several are held,
  // then one dense row per message.
  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final n = entries.length;
    Widget link(String label, VoidCallback onTap, Color ink) => DeskButton(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onTap: onTap,
          child: Text(label, style: sans(11.5, height: 15 / 11.5, color: ink)),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 3, 3, 3),
      decoration: Raised.decoration(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (n > 1)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Row(children: [
                Expanded(
                  child: Text('$n queued, sent in order when this turn ends',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          sans(11.5, height: 15 / 11.5, color: AppColors.fg3)),
                ),
                link('Clear', onClear, AppColors.fg3),
                link('Send all', onSendAll, AppColors.fg2),
              ]),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              reverse: true,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < n; i++) _row(entries[i], single: n == 1),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(DeskQueueEntry e, {required bool single}) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(children: [
          AppIcon('clock', size: 12, color: AppColors.fg3),
          const SizedBox(width: 8),
          if (e.lead != null) ...[e.lead!, const SizedBox(width: 6)],
          Expanded(
            child: Text(e.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(12,
                    height: 17 / 12,
                    color: e.muted ? AppColors.fg3 : AppColors.fg2)),
          ),
          if (single) ...[
            const SizedBox(width: 8),
            Text('Queued',
                style: sans(11, height: 15 / 11, color: AppColors.fg3)),
            const SizedBox(width: 4),
          ],
          if (e.extra != null) ...[const SizedBox(width: 6), e.extra!],
          DeskIconButton('arrow-up',
              tooltip: 'Send now', onTap: e.onSendNow, iconSize: 12),
          DeskIconButton('edit',
              tooltip: 'Edit queued message', onTap: e.onEdit, iconSize: 12),
          DeskIconButton('x',
              tooltip: 'Remove queued message',
              onTap: e.onRemove,
              iconSize: 12),
        ]),
      );
}

/// The voice-note card: timer and wave replace the toolbar.
class DeskVoiceCard extends StatelessWidget {
  const DeskVoiceCard({
    super.key,
    required this.recording,
    required this.sending,
    required this.playing,
    required this.label,
    required this.time,
    required this.wave,
    required this.onDiscard,
    required this.onPlay,
    required this.onStop,
    required this.onSend,
    this.onMore,
    this.onSeek,
    this.atLimit = false,
    this.uploading = false,
  });

  final bool recording;
  final bool atLimit;
  final bool uploading;
  final bool sending;
  final bool playing;
  final String label;
  final String time;
  final Widget wave;
  final VoidCallback onDiscard;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final VoidCallback onSend;
  final VoidCallback? onMore;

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
    Widget action(String text, VoidCallback? tap, {Color? fill, bool primary = false}) =>
        DeskButton(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          fill: tap == null ? AppColors.surface3 : fill,
          outlined: fill != null && !primary,
          hoverFill: primary ? AppColors.accent.withValues(alpha: .88) : null,
          onTap: sending ? null : tap,
          child: Text(text, style: sans(13, weight: W.label,
              color: tap == null ? AppColors.fg3 : primary ? AppColors.accentFg : AppColors.fg2)),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: _cardDecoration(hairline: false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: sans(12, color: AppColors.fg2)),
          SizedBox(height: 56, child: Row(children: [
            if (!recording) ...[
              DeskIconButton(playing ? 'pause' : 'play',
                  tooltip: playing ? 'Pause' : 'Play', onTap: onPlay),
              const SizedBox(width: 8),
            ],
            Expanded(child: _track()),
            const SizedBox(width: 12),
            Text(time, maxLines: 1, softWrap: false,
                style: mono(13, weight: FontWeight.w500, height: 18 / 13,
                    color: AppColors.fg1)),
          ])),
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            if (!recording && onMore != null)
              action('Add more', atLimit ? null : onMore, fill: Desk.secondaryFill),
            action('Cancel', onDiscard),
            if (recording)
              action('Stop', onStop, fill: Desk.secondaryFill)
            else
              action(sending ? 'Sending…' : 'Send', atLimit || uploading ? null : onSend,
                  fill: AppColors.accent, primary: true),
          ]),
        ],
      ),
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
                style: sans(14, weight: FontWeight.w600, color: AppColors.fg1)),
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
                weight: primary ? FontWeight.w600 : null, color: ink)),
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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../chat/message_items.dart' show visibleMessageWords;
import '../desk/desk_tip.dart';
import '../tap_detector.dart' show HitArea;

import '../platform.dart';
import '../fill_decoration.dart';
import '../theme.dart';
import '../widgets.dart';
import 'composer_pill.dart';
import 'flip_move.dart';
import '../mobile_kit.dart' show kAndroidLook;

export 'composer_pill.dart';
export 'composer_queue.dart';
export 'desktop_composer.dart';

/// The one composer surface: a 52px Duet pill, attach | field | trailing
/// controls. The field grows upward and the controls stay on the last line.
class ComposerCard extends StatefulWidget {
  const ComposerCard({
    super.key,
    required this.field,
    required this.send,
    this.text,
    this.banner,
    this.attach,
    this.trailing,
    this.mic,
    this.highlight = false,
    this.quiet = false,
    this.files,
  });

  /// Phone: attachments inside the card, above the words; with them the
  /// buttons take a row of their own under the field.
  final Widget? files;

  final Widget field;
  final Widget send;

  /// Draft text; wide text collapses the trailing chips to their icons.
  final ValueListenable<TextEditingValue>? text;
  final Widget? banner;
  final Widget? attach;

  /// Builds the trailing chips; `compact` asks for icon-only chips.
  final Widget Function(bool compact)? trailing;
  final Widget? mic;
  final bool highlight;

  /// Variant C transcript capsule: flat s2 with a hairline edge, send inside.
  final bool quiet;

  static double get radius => C7.pillRadius;

  /// The draft's type in the pill; one 22px line fills the 40px slot.
  static TextStyle get fieldStyle =>
      sans(C7.field, height: C7.line / C7.field, color: AppColors.fg1);

  static InputDecoration decoration(String hint,
          {TextStyle? style, Color? hintColor}) =>
      InputDecoration(
        isCollapsed: true,
        // Board: hint at 72 in the iPhone capsule (gap 4 + pad 6), 66 on
        // Android (gap 2 + pad 2).
        contentPadding: EdgeInsets.fromLTRB(kAndroidLook ? 4 : 10, 9, 4, 9),
        border: InputBorder.none,
        hintText: hint,
        hintMaxLines: 1,
        hintStyle: (style ?? TS.body()).copyWith(
            color: hintColor ?? AppColors.fg3, overflow: TextOverflow.ellipsis),
      );

  static bool _wraps(double width, String draft, BuildContext context) {
    if (draft.isEmpty) return false;
    if (draft.contains('\n')) return true;
    final p = TextPainter(
      text: TextSpan(text: visibleMessageWords(draft), style: fieldStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // Room beside attach (48) and voice plus send (96).
    return p.width > width - 8 - 48 - 96 - 8;
  }

  static bool _compact(double width, String draft) {
    if (width < 380) return true;
    if (draft.isEmpty || draft.contains('\n')) return false;
    final p = TextPainter(
      text: TextSpan(text: visibleMessageWords(draft), style: fieldStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return p.width > width - 300;
  }

  @override
  State<ComposerCard> createState() => _ComposerCardState();
}

class _ComposerCardState extends State<ComposerCard> {
  // Keeps the field's state when the layout flips between one line and many.
  final _fieldKey = GlobalKey();

  ComposerCard get _w => widget;

  @override
  Widget build(BuildContext context) {
    // Each control slides to its new place when the draft wraps or clears,
    // instead of jumping there (phone only; desktop has its own card).
    Widget move(Object id, Widget w, {bool fade = false}) =>
        kMobile ? FlipMove(id: id, fade: fade, child: w) : w;
    final field = KeyedSubtree(
        key: _fieldKey, child: move('field', _w.field, fade: true));
    final banner = _w.banner,
        attach = _w.attach == null ? null : move('attach', _w.attach!),
        rawTrailing = _w.trailing,
        mic = _w.mic == null ? null : move('mic', _w.mic!),
        send = move('send', _w.send),
        text = _w.text,
        highlight = _w.highlight;
    final Widget Function(bool)? trailing = rawTrailing == null
        ? null
        : (compact) => move('trailing', rawTrailing(compact));
    final pill = ComposerPillSurface(
      highlight: highlight,
      quiet: _w.quiet,
      // Phone attachments scroll sideways; they end at the card's inside edge.
      clip: kMobile && _w.files != null,
      child: _grow(LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<TextEditingValue>(
          valueListenable: text ?? ValueNotifier(TextEditingValue.empty),
          builder: (context, v, _) {
            final compact = ComposerCard._compact(box.maxWidth, v.text);
            Widget inSlot(Widget w) => ConstrainedBox(
                constraints: BoxConstraints(minHeight: C7.btn),
                child: Center(child: w));
            // Phone: past one line the field takes the width and the controls
            // drop to a footer row (attach, chips, voice, send).
            final files = kMobile ? _w.files : null;
            final wraps = kMobile &&
                (files != null ||
                    ComposerCard._wraps(box.maxWidth, v.text, context));
            if (wraps) {
              return FlipScope(
                  mode: wraps,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (banner != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                          child: banner,
                        ),
                      if (files != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                          child: files,
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 1, 10, 0),
                        child: field,
                      ),
                      Row(children: [
                        if (attach != null) inSlot(attach),
                        if (trailing != null) inSlot(trailing(false)),
                        const Spacer(),
                        if (mic != null) inSlot(mic),
                        if (!_sendOutside) inSlot(send),
                      ]),
                    ],
                  ));
            }
            return FlipScope(
                mode: wraps,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (banner != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                        child: banner,
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (attach != null) inSlot(attach),
                        Expanded(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: C7.btn),
                            child: Align(
                                alignment: Alignment.centerLeft, child: field),
                          ),
                        ),
                        if (trailing != null) inSlot(trailing(compact)),
                        if (mic != null) inSlot(mic),
                        if (!_sendOutside) ...[
                          const SizedBox(width: 4),
                          inSlot(send),
                        ],
                      ],
                    ),
                  ],
                ));
          },
        ),
      )),
    );
    if (!_sendOutside) return pill;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: pill),
      const SizedBox(width: 8),
      send,
    ]);
  }

  bool get _sendOutside => kMobile && kAndroidLook && !_w.quiet;

  // Phone: each new line, and the drop to the two-row layout, eases in from
  // the docked bottom edge instead of jumping.
  Widget _grow(Widget child) => !kMobile
      ? child
      : AnimatedSize(
          duration: Motion.base,
          curve: Motion.enter,
          alignment: Alignment.bottomCenter,
          child: child,
        );
}

class ComposerIconButton extends StatelessWidget {
  const ComposerIconButton(this.icon,
      {super.key,
      required this.tooltip,
      required this.onTap,
      this.color,
      this.fill,
      this.target});

  final String icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  /// Tonal plate behind the glyph (variant C attach/mic).
  final Color? fill;

  /// Touch-target diameter; defaults to [C7.btn].
  final double? target;

  @override
  Widget build(BuildContext context) {
    if (kMobile) {
      final targetD = target ?? C7.btn;
      final faceD = fill == null ? targetD : 36.0;
      return Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: () {
              tapHaptic();
              onTap();
            },
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: targetD,
              child: Center(
                child: Container(
                  key: ValueKey('composer-icon-face-$icon'),
                  width: faceD,
                  height: faceD,
                  decoration: fill == null
                      ? null
                      : BoxDecoration(color: fill, shape: BoxShape.circle),
                  child: Center(
                      child: AppIcon(icon,
                          size: 19, color: color ?? AppColors.fg2)),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final w = Material(
      color: fill ?? Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: () {
          tapHaptic();
          onTap();
        },
        customBorder: const CircleBorder(),
        child: SizedBox.square(
          dimension: target ?? C7.btn,
          child: Center(
              child: AppIcon(icon, size: 22, color: color ?? AppColors.fg2)),
        ),
      ),
    );
    return IconName(tooltip, child: w);
  }
}

class ComposerSendButton extends StatelessWidget {
  const ComposerSendButton(
      {super.key,
      required this.enabled,
      this.sending = false,
      this.stop = false,
      this.onTap,
      this.quiet = false});

  final bool enabled;
  final bool sending;
  final bool stop;
  final VoidCallback? onTap;

  /// Variant C transcript composer: a 48pt end-cap, bright when armed.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    if (kMobile) return _phone();
    final fill = !kMobile
        ? (!enabled
            ? AppColors.fg1.withValues(alpha: 0.07)
            : stop
                ? AppColors.fg1.withValues(alpha: 0.11)
                : AppColors.accentFill)
        : stop
            ? AppColors.fg1
            : AppColors.surface3;
    final ink = !kMobile
        ? (!enabled
            ? AppColors.fgDisabled
            : stop
                ? AppColors.fg1
                : AppColors.accentFg)
        : stop
            ? AppColors.bg
            : enabled
                ? AppColors.fg1
                : AppColors.fg3;
    final ShapeBorder shape = kMobile
        ? const CircleBorder()
        : RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.of(6)));
    final button = Material(
      color: fill,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: stop && onTap != null
            ? () {
                tapHaptic();
                onTap!();
              }
            : onTap,
        child: SizedBox.square(
          dimension: 28,
          child: Center(
            child: sending
                ? Spinner(size: 16, color: ink)
                : AppIcon(stop ? 'stop' : 'arrow-up',
                    size: stop ? 14 : 19, color: ink),
          ),
        ),
      ),
    );
    if (!kMobile) return button;
    // A 28 circle inside a 48 target; always visible, announced when off.
    return Semantics(
      button: true,
      enabled: enabled,
      label: stop
          ? 'Stop'
          : enabled
              ? 'Send'
              : 'Send, unavailable',
      excludeSemantics: true,
      child: SizedBox.square(dimension: 48, child: Center(child: button)),
    );
  }

  // Phone keeps its 44/48/52 touch targets, but the visible end-cap is a
  // quieter 40 plate inside them. Variant C stays round on both platforms.
  Widget _phone() {
    // Variant C overrides the Android square: one round end-cap on both.
    final android = kAndroidLook && !quiet;
    final ink = stop
        ? AppColors.bg
        : quiet && enabled
            ? AppColors.accentFg
            : enabled
                ? AppColors.fg1
                : (android ? AppColors.fg2 : AppColors.fg3);
    final fill = stop
        ? AppColors.fg1
        : quiet
            ? (enabled ? AppColors.accentFill : AppColors.surface3)
            : android
                ? const Color(0xFF3A3A37)
                : AppColors.surface3;
    final ShapeBorder shape = android
        ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))
        : const CircleBorder();
    final target = quiet ? 48.0 : (android ? 52.0 : 44.0);
    const face = 40.0;
    return Semantics(
      button: true,
      enabled: enabled,
      label: stop
          ? 'Stop'
          : enabled
              ? 'Send'
              : 'Send, unavailable',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap == null
              ? null
              : () {
                  tapHaptic();
                  onTap!();
                },
          child: SizedBox.square(
            dimension: target,
            child: Center(
              // The plate fades between off, armed and stop, and the glyph
              // turns over with a small scale, instead of snapping.
              child: AnimatedContainer(
                key: const ValueKey('composer-send-face'),
                duration: Motion.fast,
                curve: Motion.enter,
                width: face,
                height: face,
                decoration: FillShapeDecoration(color: fill, shape: shape),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: Motion.fast,
                    switchInCurve: Motion.enter,
                    switchOutCurve: Motion.exit,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: ScaleTransition(
                          scale: Tween(begin: 0.7, end: 1.0).animate(a),
                          child: child),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey(sending
                          ? 'sending'
                          : stop
                              ? 'stop'
                              : enabled
                                  ? 'send-on'
                                  : 'send-off'),
                      child: sending
                          ? Spinner(size: 16, color: ink)
                          : AppIcon(
                              stop
                                  ? 'stop'
                                  : (android ? 'send-right' : 'arrow-up'),
                              size: stop ? 13 : 19,
                              color: ink),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A control-row chip. With [onClear] set it shows a chosen value and the
/// trailing affordance clears it instead of opening the picker.
class ComposerChip extends StatelessWidget {
  const ComposerChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onClear,
    this.selected = false,
    this.compact = false,
  });

  final bool compact;
  final String icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final bool selected;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            pickHaptic();
            onTap();
          },
          borderRadius: BorderRadius.circular(16),
          child: HitArea(
            alignment: Alignment.center,
            child: Container(
              height: 32,
              decoration: BoxDecoration(
                color: selected ? AppColors.accentBg : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              padding: EdgeInsets.fromLTRB(
                  compact ? S.s8 : (kMobile ? S.of(9) : S.s8),
                  0,
                  compact
                      ? S.s8
                      : (onClear == null ? (kMobile ? S.s8 : S.of(7)) : S.s4),
                  0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AppIcon(icon,
                      size: 14,
                      color: selected ? AppColors.accent : AppColors.fg2),
                  if (!compact) SizedBox(width: S.s6),
                  if (!compact)
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxWidth: kMobile ? 110 : 140),
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(14,
                              color:
                                  selected ? AppColors.accent : AppColors.fg3)),
                    ),
                  if (compact)
                    const SizedBox.shrink()
                  else if (onClear != null)
                    IconBtn('x',
                        size: 22,
                        iconSize: 12,
                        tooltip: 'Clear',
                        onTap: onClear)
                  else ...[
                    SizedBox(width: S.of(5)),
                    AppIcon('chevron-down',
                        size: 13,
                        color: selected ? AppColors.accent : AppColors.fg3),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}

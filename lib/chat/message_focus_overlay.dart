import 'dart:async';
import 'dart:ui' show lerpDouble;
import 'dart:math' as math;

import '../app_popover.dart' show DeskGlass;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../platform.dart';
import 'package:flutter/services.dart';
import '../snippet_icons.dart';

import '../dialog_widgets.dart';
import '../emoji_text.dart';
import 'message_items.dart' show visibleMessageWords;
import '../menu_widgets.dart';
import '../message_reactions.dart' show kMoreReactionGroups;
import '../theme.dart';
import '../widgets.dart' show AppIcon;

sealed class FocusOutcome {}

class FocusReply extends FocusOutcome {}

class FocusCopy extends FocusOutcome {}

class FocusInfo extends FocusOutcome {}

class FocusUnsend extends FocusOutcome {}

class FocusTrack extends FocusOutcome {}

class FocusReact extends FocusOutcome {
  FocusReact(this.emoji);
  final String emoji;
}

class FocusMore extends FocusOutcome {}

Future<void> showMessageFocusOverlay(
  BuildContext context, {
  required Rect bubbleRect,
  required WidgetBuilder bubbleBuilder,
  required bool mine,
  required String text,
  VoidCallback? onReply,
  ValueChanged<String>? onReact,
  VoidCallback? onInfo,
  VoidCallback? onUnsend,
  VoidCallback? onTrack,
  List<String> quickReactions = const [],
  List<(String, String)> moreReactions = const [],
  Rect? Function()? liveRect,
  ValueChanged<bool>? onLifted,
}) async {
  HapticFeedback.lightImpact();
  final hasCopy = text.trim().isNotEmpty;
  final showReactions = onReact != null && quickReactions.isNotEmpty;
  final route = _FocusOverlayRoute<FocusOutcome>(
      builder: (routeContext, animation) => _LiveRect(
        first: bubbleRect,
        read: liveRect,
        builder: (rect) => MessageFocusOverlay(
        animation: animation,
        bubbleRect: rect,
        bubbleBuilder: bubbleBuilder,
        mine: mine,
        showReply: onReply != null,
        showCopy: hasCopy,
        showInfo: onInfo != null,
        showUnsend: onUnsend != null,
        showTrack: onTrack != null,
        quickReactions: showReactions ? quickReactions : const [],
        showMoreButton: showReactions && moreReactions.isNotEmpty,
        onDismiss: () => Navigator.of(routeContext).pop(),
        onPick: (result) => Navigator.of(routeContext).pop(result),
      ),
      ),
  );
  // The message hides from the first frame of its copy until the copy has
  // gone, so it never shows twice and never blinks out.
  onLifted?.call(true);
  unawaited(route.completed.whenComplete(() => onLifted?.call(false)));
  final outcome =
      await Navigator.of(context, rootNavigator: true).push<FocusOutcome>(route);
  switch (outcome) {
    case FocusReply():
      onReply?.call();
    case FocusCopy():
      Clipboard.setData(ClipboardData(text: visibleMessageWords(text)));
      if (context.mounted) toast(context, 'Copied');
    case FocusInfo():
      onInfo?.call();
    case FocusUnsend():
      onUnsend?.call();
    case FocusTrack():
      onTrack?.call();
    case FocusReact(:final emoji):
      onReact?.call(emoji);
    case FocusMore():
      if (!context.mounted || onReact == null) return;
      final picked = await showMoreReactionsSheet(
        context,
        reactions: moreReactions,
      );
      if (picked != null) onReact(picked);
    case null:
  }
}

Future<String?> showMoreReactionsSheet(
  BuildContext context, {
  required List<(String, String)> reactions,
}) =>
    showAppSheet<String>(
      context,
      title: 'Add a reaction',
      maxWidth: 420,
      maxHeight: 640,
      child: MessageReactionGrid(reactions: reactions),
    );

/// The reaction picker: titled groups of five-across tiles, each an emoji on
/// a quiet disc over what it means.
class MessageReactionGrid extends StatelessWidget {
  const MessageReactionGrid({super.key, required this.reactions});

  final List<(String, String)> reactions;

  List<(String?, List<(String, String)>)> get _groups {
    final offered = reactions.toSet();
    final seen = <(String, String)>{};
    final out = <(String?, List<(String, String)>)>[];
    for (final (title, items) in kMoreReactionGroups) {
      final kept = [for (final r in items) if (offered.contains(r)) r];
      seen.addAll(kept);
      if (kept.isNotEmpty) out.add((title, kept));
    }
    final rest = [for (final r in reactions) if (!seen.contains(r)) r];
    if (rest.isNotEmpty) out.add((null, rest));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth / 5;
        return Padding(
          padding: EdgeInsets.only(bottom: S.s8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, (title, items)) in groups.indexed) ...[
                if (title != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        0, i == 0 ? 0 : S.s16, S.s4, S.s4),
                    child: Text(title, style: sans(13, color: AppColors.fg3)),
                  ),
                Wrap(children: [
                  for (final (emoji, meaning) in items)
                    _ReactionTile(emoji: emoji, meaning: meaning, width: w),
                ]),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ReactionTile extends StatelessWidget {
  const _ReactionTile(
      {required this.emoji, required this.meaning, required this.width});
  final String emoji;
  final String meaning;
  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'React $emoji, $meaning',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).pop(emoji),
          child: SizedBox(
            width: width,
            height: 80,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: AppColors.surface2, shape: BoxShape.circle),
                  child: Text(emoji,
                      style: emojiTextStyle(24)),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    meaning,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: sans(12, color: AppColors.fg2),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Reads where the message sits on every frame, so the lifted copy and its
/// menu stay on it when the list moves (a new row, the keyboard closing).
class _LiveRect extends StatefulWidget {
  const _LiveRect(
      {required this.first, required this.read, required this.builder});

  final Rect first;
  final Rect? Function()? read;
  final Widget Function(Rect rect) builder;

  @override
  State<_LiveRect> createState() => _LiveRectState();
}

class _LiveRectState extends State<_LiveRect>
    with SingleTickerProviderStateMixin {
  late Rect _rect = widget.first;
  Ticker? _ticker;

  @override
  void initState() {
    super.initState();
    if (widget.read == null) return;
    _ticker = createTicker((_) {
      final next = widget.read!();
      if (next == null || !mounted) return;
      if ((next.top - _rect.top).abs() < 0.25 &&
          (next.left - _rect.left).abs() < 0.25 &&
          (next.height - _rect.height).abs() < 0.25 &&
          (next.width - _rect.width).abs() < 0.25) {
        return;
      }
      setState(() => _rect = next);
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_rect);
}

class _FocusOverlayRoute<T> extends PageRoute<T> {
  _FocusOverlayRoute({required this.builder});

  final Widget Function(BuildContext context, Animation<double> animation)
      builder;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Motion.open;

  @override
  Duration get reverseTransitionDuration => Motion.close;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      builder(context, animation);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child;
}

class MessageFocusOverlay extends StatelessWidget {
  const MessageFocusOverlay({
    super.key,
    required this.animation,
    required this.bubbleRect,
    required this.bubbleBuilder,
    required this.mine,
    required this.showReply,
    required this.showCopy,
    required this.showInfo,
    this.showUnsend = false,
    this.showTrack = false,
    required this.quickReactions,
    required this.showMoreButton,
    required this.onDismiss,
    required this.onPick,
  });

  final Animation<double> animation;
  final Rect bubbleRect;
  final WidgetBuilder bubbleBuilder;
  final bool mine;
  final bool showReply;
  final bool showCopy;
  final bool showInfo;
  final bool showUnsend;
  final bool showTrack;
  final List<String> quickReactions;
  final bool showMoreButton;
  final VoidCallback onDismiss;
  final ValueChanged<FocusOutcome> onPick;

  static const _gap = 10.0;
  // Desktop (MSG-08): a 36 bar of 28 targets, 28 rows on a 200 card.
  static double get _barHeight => kMobile ? 44.0 : 36.0;
  static double get _cardWidth => 200.0;
  static double get _rowHeight => kMobile ? 44.0 : 28.0;
  static const _sideMargin = 16.0;

  @override
  Widget build(BuildContext context) {
    final calm = reduceMotion(context);
    final media = MediaQuery.of(context);
    final screen = media.size;
    final pad = media.padding;

    final hasReactions = quickReactions.isNotEmpty;
    // Desktop moves More from the emoji bar into the action card.
    final deskMore = !kMobile && showMoreButton;
    final actionCount = (showReply ? 1 : 0) +
        (showCopy ? 1 : 0) +
        (showInfo ? 1 : 0) +
        (showUnsend ? 1 : 0) +
        (showTrack ? 1 : 0) +
        (deskMore ? 1 : 0);
    final hasActions = actionCount > 0;
    final actionsHeight = actionCount == 0
        ? 0.0
        : actionCount * _rowHeight + (kMobile ? (actionCount - 1) * 1.0 : 8.0);

    if (kMobile) {
      return _buildPhone(context, calm, screen, pad, hasReactions,
          actionCount);
    }

    final barSection = hasReactions ? _barHeight + _gap : 0.0;
    final cardSection = hasActions ? _gap + actionsHeight : 0.0;

    final topMin = pad.top + 12.0;
    final bottomMax = screen.height - pad.bottom - 12.0;
    final maxBubbleH = screen.height * 0.45;
    final availableForBubble =
        math.max(48.0, (bottomMax - topMin) - barSection - cardSection);
    final cappedH = math.min(maxBubbleH, availableForBubble);
    final displayBubbleH = math.min(bubbleRect.height, cappedH);
    final clipped = bubbleRect.height > displayBubbleH + 0.5;

    final minBubbleTop = topMin + barSection;
    final maxBubbleTop =
        math.max(minBubbleTop, bottomMax - displayBubbleH - cardSection);
    final bubbleTop =
        bubbleRect.top.clamp(minBubbleTop, maxBubbleTop).toDouble();

    final bubbleW = math.min(
        bubbleRect.width, math.max(40.0, screen.width - _sideMargin * 2));
    final bubbleLeft = bubbleRect.left
        .clamp(
          _sideMargin,
          math.max(_sideMargin, screen.width - _sideMargin - bubbleW),
        )
        .toDouble();
    final bubbleRight = bubbleLeft + bubbleW;

    final barTop = bubbleTop - _barHeight - _gap;
    final cardTop = bubbleTop + displayBubbleH + _gap;

    final cardLeft = (mine ? bubbleRight - _cardWidth : bubbleLeft)
        .clamp(
          _sideMargin,
          math.max(_sideMargin, screen.width - _sideMargin - _cardWidth),
        )
        .toDouble();

    final estimatedBarW = math.min(
      screen.width - _sideMargin * 2,
      kMobile
          ? 8.0 + quickReactions.length * 40.0 + (showMoreButton ? 44.0 : 0.0)
          : 8.0 + quickReactions.length * 28.0,
    );
    final barLeft = (mine ? bubbleRight - estimatedBarW : bubbleLeft)
        .clamp(
          _sideMargin,
          math.max(_sideMargin, screen.width - _sideMargin - estimatedBarW),
        )
        .toDouble();

    return CallbackShortcuts(
      bindings: {SingleActivator(LogicalKeyboardKey.escape): onDismiss},
      child: Focus(
        autofocus: true,
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
          final raw = animation.value;
          final t = raw.clamp(0.0, 1.0);
          final curveT = animation.status == AnimationStatus.reverse
              ? Motion.exit.transform(t)
              : Motion.enter.transform(raw);
          final barOpacity = calm ? t : const Interval(0.0, 0.72).transform(t);
          final bubbleScale = calm ? 1.0 : 0.96 + 0.04 * curveT;
          final barScale = calm ? 1.0 : 0.84 + 0.16 * curveT;

          Widget bubble = Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: bubbleW,
              child: bubbleBuilder(context),
            ),
          );
          final unboundedBubble = OverflowBox(
            alignment: Alignment.topCenter,
            minWidth: bubbleW,
            maxWidth: bubbleW,
            minHeight: 0,
            maxHeight: double.infinity,
            child: bubble,
          );
          bubble = ClipRect(
            child: clipped
                ? ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.0, 0.78, 1.0],
                      colors: [Colors.white, Colors.white, Colors.transparent],
                    ).createShader(bounds),
                    child: unboundedBubble,
                  )
                : unboundedBubble,
          );

          // Spec CH-10: the dark scrim 0.58, the light one warm at 0.36.
          final base = kMobile ? Colors.black : AppColors.glassScrim;
          final scrimColor = base.withValues(alpha: (kMobile ? 0.60 : base.a) * t);
          final backdrop = ColoredBox(color: scrimColor);

          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDismiss,
                  child: backdrop,
                ),
              ),
              Positioned(
                left: bubbleLeft,
                top: bubbleTop,
                width: bubbleW,
                height: displayBubbleH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scale: bubbleScale,
                        alignment: Alignment.center,
                        child: bubble,
                      ),
                    ),
                  ),
                ),
              ),
              if (hasReactions)
                Positioned(
                  left: barLeft,
                  top: barTop,
                  child: Opacity(
                    opacity: barOpacity,
                    child: Transform.scale(
                      scale: barScale,
                      alignment:
                          mine ? Alignment.bottomRight : Alignment.bottomLeft,
                      child: _ReactionBar(
                        reactions: quickReactions,
                        onReact: (emoji) => onPick(FocusReact(emoji)),
                      ),
                    ),
                  ),
                ),
              if (hasActions)
                Positioned(
                  left: cardLeft,
                  top: cardTop,
                  width: _cardWidth,
                  child: Opacity(
                    opacity: barOpacity,
                    child: Transform.scale(
                      scale: barScale,
                      alignment: mine ? Alignment.topRight : Alignment.topLeft,
                      child: _ActionsCard(
                        showReply: showReply,
                        showCopy: showCopy,
                        showInfo: showInfo,
                        showUnsend: showUnsend,
                        showTrack: showTrack,
                        showMore: deskMore,
                        onReply: () => onPick(FocusReply()),
                        onCopy: () => onPick(FocusCopy()),
                        onInfo: () => onPick(FocusInfo()),
                        onUnsend: () => onPick(FocusUnsend()),
                        onTrack: () => onPick(FocusTrack()),
                        onMore: () => onPick(FocusMore()),
                      ),
                    ),
                  ),
                ),
            ],
          );
            },
          ),
        ),
      ),
    );
  }
}

/// Room beside the lifted copy for what hangs past the bubble's sides.
const double _overhang = 16;

extension on MessageFocusOverlay {
  // Phone: the lifted bubble plus one Quiet menu anchored to its edge.
  Widget _buildPhone(BuildContext context, bool calm, Size screen,
      EdgeInsets pad, bool hasReactions, int actionCount) {
    const gap = 8.0;
    const side = MessageFocusOverlay._sideMargin;
    final topMin = pad.top + 12.0;
    final bottomMax = screen.height - pad.bottom - 12.0;
    final menuW = math.min(QuietFocusMenu.width, screen.width - side * 2);
    final menuH = QuietFocusMenu.heightFor(
        reactions: hasReactions, actions: actionCount);
    final menuMaxH = math.max(44.0, bottomMax - topMin);
    final shownMenuH = math.min(menuH, menuMaxH);

    final availableForBubble =
        math.max(48.0, (bottomMax - topMin) - gap - shownMenuH);
    final displayBubbleH = math.min(bubbleRect.height,
        math.min(screen.height * 0.45, availableForBubble));
    final clipped = bubbleRect.height > displayBubbleH + 0.5;

    var bubbleTop = bubbleRect.top
        .clamp(topMin, math.max(topMin, bottomMax - displayBubbleH))
        .toDouble();
    // Prefer dropping below; flip above near the bottom; else lift the bubble.
    final fitsBelow = bubbleTop + displayBubbleH + gap + shownMenuH <= bottomMax;
    final fitsAbove = bubbleTop - gap - shownMenuH >= topMin;
    final below = fitsBelow || !fitsAbove;
    if (!fitsBelow && !fitsAbove) {
      bubbleTop = math.max(
          topMin, bottomMax - displayBubbleH - gap - shownMenuH);
    }
    final menuTop = (below
            ? bubbleTop + displayBubbleH + gap
            : bubbleTop - gap - shownMenuH)
        .clamp(topMin, math.max(topMin, bottomMax - shownMenuH))
        .toDouble();

    final bubbleW =
        math.min(bubbleRect.width, math.max(40.0, screen.width - side * 2));
    final bubbleLeft = bubbleRect.left
        .clamp(side, math.max(side, screen.width - side - bubbleW))
        .toDouble();
    final bubbleRight = bubbleLeft + bubbleW;
    final menuLeft = (mine ? bubbleRight - menuW : bubbleLeft)
        .clamp(side, math.max(side, screen.width - side - menuW))
        .toDouble();
    final origin = below
        ? (mine ? Alignment.topRight : Alignment.topLeft)
        : (mine ? Alignment.bottomRight : Alignment.bottomLeft);

    return CallbackShortcuts(
      bindings: {SingleActivator(LogicalKeyboardKey.escape): onDismiss},
      child: Focus(
        autofocus: true,
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final raw = animation.value;
              final t = raw.clamp(0.0, 1.0);
              final curveT = animation.status == AnimationStatus.reverse
                  ? Motion.exit.transform(t)
                  : Motion.enter.transform(raw);
              final menuOpacity =
                  calm ? t : const Interval(0.0, 0.72).transform(t);
              final menuScale = calm ? 1.0 : 0.9 + 0.1 * curveT;
              // The copy starts exactly on the message and, only where the
              // menu needs room, slides to its place; closing reverses it.
              final shown = calm ? t : curveT;
              final copyTop = lerpDouble(bubbleRect.top, bubbleTop, shown)!;
              final copyLeft = lerpDouble(bubbleRect.left, bubbleLeft, shown)!;
              final copyH =
                  lerpDouble(bubbleRect.height, displayBubbleH, shown)!;

              final unbounded = OverflowBox(
                alignment: Alignment.topCenter,
                minWidth: bubbleW,
                maxWidth: bubbleW,
                minHeight: 0,
                maxHeight: double.infinity,
                child: Material(
                  type: MaterialType.transparency,
                  child: SizedBox(width: bubbleW, child: bubbleBuilder(context)),
                ),
              );
              final bubble = SizedBox.expand(
                child: clipped
                    ? ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.78, 1.0],
                          colors: [
                            Colors.white,
                            Colors.white,
                            Colors.white.withValues(alpha: 1 - shown),
                          ],
                        ).createShader(bounds),
                        child: unbounded,
                      )
                    : unbounded,
              );

              final backdrop =
                  ColoredBox(color: Colors.black.withValues(alpha: 0.60 * t));

              return Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onDismiss,
                      child: backdrop,
                    ),
                  ),
                  // Wider than the bubble by what may hang past its sides,
                  // such as a reaction badge, so the clip spares it.
                  Positioned(
                    left: copyLeft - _overhang,
                    top: copyTop,
                    width: bubbleW + _overhang * 2,
                    height: copyH,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {},
                      child: IgnorePointer(
                        child: ClipRect(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: _overhang),
                            child: bubble,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (hasReactions || actionCount > 0)
                    Positioned(
                      left: menuLeft,
                      top: menuTop,
                      width: menuW,
                      child: Opacity(
                        opacity: menuOpacity,
                        child: Transform.scale(
                          scale: menuScale,
                          alignment: origin,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: menuMaxH),
                            child: QuietFocusMenu(
                              reactions: quickReactions,
                              showMore: showMoreButton,
                              showReply: showReply,
                              showCopy: showCopy,
                              showInfo: showInfo,
                              showTrack: showTrack,
                              showUnsend: showUnsend,
                              onPick: onPick,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The phone focus menu: one borderless surface2 card, radius 16, with the
/// quick reactions as its first row and 44 action rows below.
class QuietFocusMenu extends StatelessWidget {
  const QuietFocusMenu({
    super.key,
    required this.reactions,
    required this.showMore,
    required this.showReply,
    required this.showCopy,
    required this.showInfo,
    required this.showTrack,
    required this.showUnsend,
    required this.onPick,
  });

  final List<String> reactions;
  final bool showMore;
  final bool showReply;
  final bool showCopy;
  final bool showInfo;
  final bool showTrack;
  final bool showUnsend;
  final ValueChanged<FocusOutcome> onPick;

  static const width = 256.0;
  static const rowHeight = 44.0;
  static const radius = 16.0;
  static const _vPad = 6.0;

  static double heightFor({required bool reactions, required int actions}) =>
      _vPad * 2 +
      (reactions ? rowHeight : 0) +
      (reactions && actions > 0 ? 1 : 0) +
      actions * rowHeight;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (showReply)
        _QuietRow(label: 'Reply', icon: 'reply', onTap: () => onPick(FocusReply())),
      if (showCopy)
        _QuietRow(label: 'Copy', icon: 'copy', onTap: () => onPick(FocusCopy())),
      if (showInfo)
        _QuietRow(
            label: 'Message info',
            icon: 'info',
            onTap: () => onPick(FocusInfo())),
      if (showTrack)
        _QuietRow(
            label: 'Track',
            icon: 'list-checks',
            onTap: () => onPick(FocusTrack())),
      if (showUnsend)
        _QuietRow(
            label: 'Unsend',
            icon: 'trash',
            danger: true,
            onTap: () => onPick(FocusUnsend())),
    ];
    return Container(
      key: const ValueKey('message-focus-menu'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: _vPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (reactions.isNotEmpty)
                SizedBox(
                  height: rowHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(children: [
                      for (final emoji in reactions)
                        Expanded(
                          child: Semantics(
                            button: true,
                            label: 'React $emoji',
                            child: InkResponse(
                              radius: 20,
                              onTap: () => onPick(FocusReact(emoji)),
                              child: Center(
                                child: Text(emoji, style: emojiTextStyle(20)),
                              ),
                            ),
                          ),
                        ),
                      if (showMore)
                        Expanded(
                          child: Semantics(
                            button: true,
                            label: 'More reactions',
                            child: InkResponse(
                              radius: 20,
                              onTap: () => onPick(FocusMore()),
                              child: Center(
                                child: AppIcon('plus',
                                    size: 20, color: AppColors.fg1),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
              if (reactions.isNotEmpty && rows.isNotEmpty)
                Container(height: 1, color: AppColors.line),
              ...rows,
            ],
          ),
        ),
      ),
    );
  }
}

class _QuietRow extends StatelessWidget {
  const _QuietRow({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final String icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? AppColors.danger : AppColors.fg1;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: QuietFocusMenu.rowHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              AppIcon(icon, size: 20, color: ink),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(15, color: ink)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ReactionBar extends StatelessWidget {
  const _ReactionBar({
    required this.reactions,
    required this.onReact,
  });

  final List<String> reactions;
  final ValueChanged<String> onReact;

  Widget _desk() => DeskGlass(
      radius: 10,
      child: Container(
        height: 36,
        padding: const EdgeInsets.all(4),
        child: Material(
          type: MaterialType.transparency,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final emoji in reactions)
              Semantics(
                button: true,
                label: 'React $emoji',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  hoverColor: AppColors.surface3,
                  onTap: () => onReact(emoji),
                  child: SizedBox.square(
                    dimension: 28,
                    child: Center(
                      child: Text(emoji,
                          style: emojiTextStyle(16)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    return _desk();
  }
}


class _ActionsCard extends StatelessWidget {
  const _ActionsCard({
    required this.showReply,
    required this.showCopy,
    required this.showInfo,
    required this.onReply,
    required this.onCopy,
    required this.onInfo,
    this.showUnsend = false,
    this.onUnsend,
    this.showTrack = false,
    this.onTrack,
    this.showMore = false,
    this.onMore,
  });

  final bool showReply;
  final bool showCopy;
  final bool showInfo;
  final VoidCallback onReply;
  final VoidCallback onCopy;
  final VoidCallback onInfo;
  final bool showUnsend;
  final VoidCallback? onUnsend;
  final bool showTrack;
  final VoidCallback? onTrack;
  final bool showMore;
  final VoidCallback? onMore;

  Widget _desk() => DeskGlass(
      radius: 10,
      child: Container(
        padding: const EdgeInsets.all(4),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showReply)
                _ActionRow(
                    label: 'Reply',
                    icon: SnippetIcons.arrowElbowUpLeft,
                    onTap: onReply),
              if (showCopy)
                _ActionRow(label: 'Copy', icon: SnippetIcons.copy, onTap: onCopy),
              if (showInfo)
                _ActionRow(
                    label: 'Message info',
                    icon: SnippetIcons.info,
                    onTap: onInfo),
              if (showTrack && onTrack != null)
                _ActionRow(
                    label: 'Track',
                    icon: SnippetIcons.listChecks,
                    onTap: onTrack!),
              if (showMore && onMore != null)
                _ActionRow(
                    label: 'More', icon: SnippetIcons.dotsThree, onTap: onMore!),
              if (showUnsend && onUnsend != null)
                _ActionRow(
                    label: 'Unsend',
                    icon: SnippetIcons.trash,
                    danger: true,
                    onTap: onUnsend!),
            ],
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    return _desk();
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  // Desktop: 28 rows, icon 14 fg3, label 12/400 fg1 (DL-02 menu row).
  Widget _desk() => InkWell(
        borderRadius: BorderRadius.circular(6),
        hoverColor: AppColors.surface3,
        onTap: onTap,
        child: SizedBox(
          height: 28,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              Icon(icon,
                  size: 14, color: danger ? AppColors.danger : AppColors.fg3),
              const SizedBox(width: 8),
              Expanded(
                child: Text(label,
                    style: sans(12,
                        color: danger ? AppColors.danger : AppColors.fg1)),
              ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return _desk();
  }
}

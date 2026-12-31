
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mobile_kit/tokens.dart' show MK;
import '../mochi.dart';
import '../platform.dart' show kMobile;
import '../tap_detector.dart' show TapDetector;
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import '../fill_decoration.dart';

/// The reply's context, one quiet line above the bubble on phone:
/// a bent arrow and the start of the message it answers. No box,
/// no bar.
class ReplyContextLine extends StatelessWidget {
  const ReplyContextLine({
    super.key,
    required this.text,
    this.author,
    this.mine = false,
    this.deleted = false,
    this.onTap,
  });

  final String text;

  /// Group chats name who wrote the original; a 1:1 leaves it out.
  final String? author;
  final bool mine;
  final bool deleted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final style = sans(13, height: 18 / 13, color: AppColors.fg3);
    final line = deleted
        ? 'Original message deleted'
        : author == null
            ? text
            : '$author: $text';
    // The spine drops from the line into the bubble's top edge, so the
    // quote reads as attached to the reply under it.
    const gap = 5.0;
    final spine = CustomPaint(
        size: const Size(18, 18),
        painter: _ReplySpine(AppColors.border2, mirror: mine, reach: gap + 4));
    final words = Flexible(
      child: Text(line,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: deleted ? style.copyWith(fontStyle: FontStyle.italic) : style),
    );
    final row = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: gap),
        child: Row(
            mainAxisSize: MainAxisSize.min,
            children: mine
                ? [words, const SizedBox(width: 4), spine]
                : [spine, const SizedBox(width: 4), words]),
      ),
    );
    final labelled = Semantics(
      button: onTap != null,
      label: deleted ? line : 'In reply to $line',
      excludeSemantics: true,
      child: row,
    );
    if (onTap == null) return labelled;
    // No 44pt hit box here: it pushed the line away from its bubble. The
    // line and its padding take the tap.
    return TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: labelled,
    );
  }
}

/// A thin spine from the bubble below up into the quoted line: up, a soft
/// bend, then across to the words. [reach] runs it past the bottom edge to
/// meet the bubble. [mirror] bends the other way for your own replies.
class _ReplySpine extends CustomPainter {
  const _ReplySpine(this.color, {this.mirror = false, this.reach = 0});
  final Color color;
  final bool mirror;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    if (mirror) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    const x = 6.0, r = 6.0;
    final mid = size.height / 2;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
        Path()
          ..moveTo(x, size.height + reach)
          ..lineTo(x, mid + r)
          ..quadraticBezierTo(x, mid, x + r, mid)
          ..lineTo(size.width, mid),
        p);
  }

  @override
  bool shouldRepaint(_ReplySpine old) =>
      old.color != color || old.mirror != mirror || old.reach != reach;
}

/// Phone: who has read your message, as small faces tucked under the
/// bubble's corner. Three faces at most, then "+n".
class SeenFaces extends StatelessWidget {
  const SeenFaces({
    super.key,
    required this.agentIds,
    required this.names,
    this.size = 16,
  });

  final List<String> agentIds;
  final List<String> names;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (agentIds.isEmpty) return const SizedBox.shrink();
    final shown = agentIds.take(3).toList();
    final extra = agentIds.length - shown.length;
    final d = size + 3; // face plus its ring
    final step = size * 0.62;
    final stack = SizedBox(
      height: d,
      width: d + (shown.length - 1) * step,
      child: Stack(children: [
        for (var i = 0; i < shown.length; i++)
          Positioned(
            right: i * step,
            child: Container(
              key: ValueKey('seen-face-${shown[shown.length - 1 - i]}'),
              width: d,
              height: d,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(d / 2),
                color: AppColors.bg,
                border: Border.all(color: AppColors.bg, width: 1.5),
              ),
              child: bareOnPhone(AgentMochi(shown[shown.length - 1 - i], size: size)),
            ),
          ),
      ]),
    );
    final label = names.isEmpty
        ? 'Seen'
        : names.length == 1
            ? 'Seen by ${names.first}'
            : 'Seen by ${names.take(names.length - 1).join(', ')} and ${names.last}';
    if (!kMobile) {
      // Desktop: the faces, then the words, quiet, under your newest message.
      final words = names.isEmpty
          ? 'Seen'
          : names.length == 1
              ? 'Seen by ${names.first}'
              : 'Seen by ${names.length}';
      return Semantics(
        label: label,
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          stack,
          const SizedBox(width: 6),
          Text(words, style: sans(12, height: 16 / 12, color: AppColors.fg3)),
        ]),
      );
    }
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (extra > 0) ...[
          Text('+$extra',
              style: sans(11, color: AppColors.fg3, tabular: true)),
          const SizedBox(width: 3),
        ],
        stack,
      ]),
    );
  }
}

/// Phone: the focused reply replaces the transcript with the selected
/// message above a plain "Reply" field with the keyboard up.
/// [onSend] gets the typed text and sends it as the reply. Closing with text
/// still in the field hands it to [onClose] so nothing typed is lost.
Future<void> showPhoneReplyFocus(
  BuildContext context, {
  required Widget header,
  required WidgetBuilder bubbleBuilder,
  required bool mine,
  required ValueChanged<String> onSend,
  String? time,
  String hint = 'Reply',
  String initialText = '',
  ValueChanged<String>? onClose,
}) async {
  HapticFeedback.selectionClick();
  final result = await Navigator.of(context, rootNavigator: true).push<_Closed>(
    PageRouteBuilder<_Closed>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, animation, _) => PhoneReplyFocus(
        animation: animation,
        header: header,
        bubbleBuilder: bubbleBuilder,
        mine: mine,
        time: time,
        hint: hint,
        initialText: initialText,
      ),
    ),
  );
  switch (result) {
    case _Sent(:final text):
      onSend(text);
    case _Dismissed(:final text):
      onClose?.call(text);
    case null:
      onClose?.call('');
  }
}

sealed class _Closed {}

class _Sent extends _Closed {
  _Sent(this.text);
  final String text;
}

class _Dismissed extends _Closed {
  _Dismissed(this.text);
  final String text;
}

/// The face over a name pill that tops the focused reply.
class ReplyFocusHeader extends StatelessWidget {
  const ReplyFocusHeader({super.key, required this.name, this.agentId});

  final String name;
  final String? agentId;

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MK.hairline),
      ),
      child: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: sans(13.5, weight: W.strong, color: AppColors.fg1)),
    );
    final id = agentId;
    if (id == null) return pill;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      AgentMochi(id, size: 52),
      Transform.translate(offset: const Offset(0, -6), child: pill),
    ]);
  }
}

class PhoneReplyFocus extends StatefulWidget {
  const PhoneReplyFocus({
    super.key,
    required this.animation,
    required this.header,
    required this.bubbleBuilder,
    required this.mine,
    this.time,
    this.hint = 'Reply',
    this.initialText = '',
  });

  final Animation<double> animation;
  final Widget header;
  final WidgetBuilder bubbleBuilder;
  final bool mine;
  final String? time;
  final String hint;
  final String initialText;

  @override
  State<PhoneReplyFocus> createState() => _PhoneReplyFocusState();
}

class _PhoneReplyFocusState extends State<PhoneReplyFocus> {
  late final TextEditingController _input =
      TextEditingController(text: widget.initialText);
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop(_Dismissed(_input.text));

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(_Sent(text));
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final canSend = _input.text.trim().isNotEmpty;
    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, child) {
        final t = Curves.easeOut.transform(widget.animation.value);
        // Fade to a solid page so the original timestamp and composer
        // cannot show through behind their focused counterparts.
        final backdrop = ColoredBox(color: AppColors.bg.withValues(alpha: t));
        return Stack(children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('reply-focus-backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: backdrop,
            ),
          ),
          Opacity(opacity: t, child: child),
        ]);
      },
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.only(
              top: mq.padding.top,
              bottom: mq.viewInsets.bottom > 0
                  ? mq.viewInsets.bottom
                  : mq.padding.bottom),
          child: Column(children: [
            SizedBox(
              height: 96,
              child: Stack(children: [
                Align(
                    alignment: const Alignment(0, -0.2),
                    child: widget.header),
                Positioned(
                  right: 12,
                  top: 8,
                  child: Semantics(
                    button: true,
                    label: 'Close reply',
                    excludeSemantics: true,
                    child: TapDetector(
                      key: const ValueKey('reply-focus-close'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _close,
                      child: SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: AppColors.surface2,
                              shape: BoxShape.circle,
                              border: Border.all(color: MK.hairline),
                            ),
                            child: Center(
                                child: AppIcon('x',
                                    size: 18, color: AppColors.fg1)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (widget.time != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(widget.time!,
                            style: sans(12.5,
                                color: AppColors.fg3, tabular: true)),
                      ),
                    Flexible(
                      child: SingleChildScrollView(
                        reverse: true,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Align(
                          alignment: widget.mine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                                maxWidth: (mq.size.width - 32) * 0.84),
                            child: IgnorePointer(
                              child: KeyedSubtree(
                                key: const ValueKey('reply-focus-bubble'),
                                child: widget.bubbleBuilder(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.fromLTRB(18, 4, 8, 4),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: MK.hairline),
                ),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('reply-focus-field'),
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      keyboardType: TextInputType.multiline,
                      cursorColor: AppColors.fg1,
                      style: sans(16, height: 22 / 16, color: AppColors.fg1),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: widget.hint,
                        hintStyle: sans(16, color: AppColors.fg3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Semantics(
                    button: true,
                    enabled: canSend,
                    label: 'Send reply',
                    excludeSemantics: true,
                    child: TapDetector(
                      key: const ValueKey('reply-focus-send'),
                      behavior: HitTestBehavior.opaque,
                      onTap: canSend ? _send : null,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            width: 34,
                            height: 34,
                            decoration: FillDecoration(
                              color: canSend
                                  ? AppColors.fg1
                                  : AppColors.surface3,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: AppIcon('arrow-up',
                                  size: 17,
                                  color: canSend
                                      ? AppColors.bg
                                      : AppColors.fg3),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

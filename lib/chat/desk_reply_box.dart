import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_popover.dart' show DeskGlass;
import '../composer/desktop_composer.dart' show DeskComposerCard;
import '../desk/reader/reader_header.dart' show ReaderPressable;
import '../theme.dart';
import '../widgets.dart';

/// Where the message being answered sits on screen, set by the message just
/// before it asks for a reply, so the reply box can open beside it.
class DeskReplyAnchor {
  DeskReplyAnchor._();

  static Rect? rect;

  /// The rect once, so a later reply from the composer opens nothing.
  static Rect? take() {
    final r = rect;
    rect = null;
    return r;
  }
}

/// Desktop: answering a message, or words picked from it, opens a small box
/// right under that message. The quote sits on top behind a thin accent bar,
/// the text under it, then the mic and send.
///
/// [onSend] gets the typed words. Closed unsent, [onClose] gets them back so
/// they can wait in the main composer. [onVoice] hands the reply to the main
/// composer's recorder.
Future<void> showDeskReplyBox(
  BuildContext context, {
  required Rect anchor,
  required String quote,
  String initialText = '',
  required ValueChanged<String> onSend,
  ValueChanged<String>? onClose,
  ValueChanged<String>? onVoice,
}) async {
  var sent = false;
  var text = initialText;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close reply',
    barrierColor: Colors.transparent,
    transitionDuration: Motion.quick,
    transitionBuilder: (ctx, a, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Motion.enter),
      child: child,
    ),
    pageBuilder: (ctx, _, __) => _ReplyLayer(
      anchor: anchor,
      quote: quote,
      initialText: initialText,
      onChanged: (t) => text = t,
      onSend: (t) {
        sent = true;
        Navigator.of(ctx).pop();
        onSend(t);
      },
      onVoice: onVoice == null
          ? null
          : (t) {
              sent = true;
              Navigator.of(ctx).pop();
              onVoice(t);
            },
    ),
  );
  if (!sent) onClose?.call(text);
}

class _ReplyLayer extends StatelessWidget {
  const _ReplyLayer({
    required this.anchor,
    required this.quote,
    required this.initialText,
    required this.onChanged,
    required this.onSend,
    this.onVoice,
  });

  final Rect anchor;
  final String quote;
  final String initialText;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSend;
  final ValueChanged<String>? onVoice;

  static const double _width = 500;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(_width, screen.width - 32);
    // Under the message, lined up with its left edge, kept on screen. Near
    // the bottom it opens above the message instead.
    final left = anchor.left.clamp(16.0, screen.width - width - 16);
    final below = anchor.bottom + _gap;
    final room = screen.height - below - 16;
    final box = DeskReplyBox(
      quote: quote,
      initialText: initialText,
      onChanged: onChanged,
      onSend: onSend,
      onVoice: onVoice,
    );
    return Stack(children: [
      Positioned(
        left: left,
        width: width,
        top: room >= 140 ? below : null,
        bottom: room >= 140 ? null : screen.height - anchor.top + _gap,
        child: box,
      ),
    ]);
  }
}

/// The reply box itself: the composer's own fill and shape, no shadow.
class DeskReplyBox extends StatefulWidget {
  const DeskReplyBox({
    super.key,
    required this.quote,
    this.initialText = '',
    this.onChanged,
    required this.onSend,
    this.onVoice,
  });

  final String quote;
  final String initialText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String> onSend;
  final ValueChanged<String>? onVoice;

  @override
  State<DeskReplyBox> createState() => _DeskReplyBoxState();
}

class _DeskReplyBoxState extends State<DeskReplyBox> {
  late final _input = TextEditingController(text: widget.initialText)
    ..addListener(_changed);
  final _focus = FocusNode();

  void _changed() {
    widget.onChanged?.call(_input.text);
    setState(() {});
  }

  bool get _canSend => _input.text.trim().isNotEmpty;

  void _send() {
    if (!_canSend) return;
    widget.onSend(_input.text.trim());
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quote = widget.quote.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Material(
      type: MaterialType.transparency,
      // The same frosted glass as every menu, so it reads apart from the
      // messages it floats over, with no shadow.
      child: DeskGlass(
        key: const ValueKey('desk-reply-box'),
        radius: 20,
        child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                width: 2.5,
                height: 17,
                decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(quote,
                    key: const ValueKey('desk-reply-quote'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13.5, height: 18 / 13.5, color: AppColors.fg3)),
              ),
              const SizedBox(width: 6),
            ]),
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): _send,
                      const SingleActivator(LogicalKeyboardKey.escape): () =>
                          Navigator.of(context).maybePop(),
                    },
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      autofocus: true,
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      style: DeskComposerCard.fieldStyle,
                      cursorColor: AppColors.fg1,
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: 'Reply',
                        hintStyle: DeskComposerCard.fieldStyle
                            .copyWith(color: DeskComposerCard.hintColor),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.onVoice != null) ...[
                const SizedBox(width: 6),
                ReaderPressable(
                  tooltip: 'Record',
                  onTap: () => widget.onVoice!(_input.text),
                  radius: 16,
                  child: SizedBox.square(
                    dimension: 32,
                    child: Center(
                        child: AppIcon('mic', size: 17, color: AppColors.fg3)),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              ReaderPressable(
                tooltip: 'Send',
                onTap: _canSend ? _send : null,
                radius: 16,
                fill: _canSend
                    ? AppColors.accent
                    : AppColors.fg1.withValues(alpha: 0.10),
                child: SizedBox.square(
                  key: const ValueKey('desk-reply-send'),
                  dimension: 32,
                  child: Center(
                    child: AppIcon('arrow-up',
                        size: 16,
                        color: _canSend ? AppColors.accentFg : AppColors.fg3),
                  ),
                ),
              ),
            ]),
          ],
        ),
      )),
    );
  }
}

/// Fire and forget, for call sites that do not wait.
void openDeskReplyBox(
  BuildContext context, {
  required Rect anchor,
  required String quote,
  String initialText = '',
  required ValueChanged<String> onSend,
  ValueChanged<String>? onClose,
  ValueChanged<String>? onVoice,
}) =>
    unawaited(showDeskReplyBox(context,
        anchor: anchor,
        quote: quote,
        initialText: initialText,
        onSend: onSend,
        onClose: onClose,
        onVoice: onVoice));

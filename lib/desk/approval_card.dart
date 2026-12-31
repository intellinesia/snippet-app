import '../chat/message_items.dart' show MessageItemSurface;
import 'reader/density.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart' show DaemonClient;
import '../chat/message_body.dart' show ChatMessageWithAttachments;
import '../approval_answers.dart';
import '../components.dart' show Spinner;
import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../page_action.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import 'desk_button.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;
import 'reader/reader_header.dart' show ReaderPressable;

/// Where an answer to an approval has got to.
enum ApprovalSend {
  ready,
  sending,
  failedApprove,
  failedDeny,
  offline;

  /// From an [answer] given anywhere. A failed standing approval is offered
  /// again only by a card in [kinds], since the others cannot repeat it.
  static ApprovalSend of(ApprovalAnswer? answer,
          {bool busy = false,
          String? failed,
          bool offline = false,
          Set<String> kinds = const {'approve', 'deny'}}) =>
      busy || (answer != null && !answer.failed)
          ? sending
          : offline
              ? ApprovalSend.offline
              : switch (answer != null && kinds.contains(answer.kind)
                    ? answer.kind
                    : failed) {
                  null => ready,
                  'deny' => failedDeny,
                  _ => failedApprove,
                };
}

TextStyle approvalCommandStyle(Color color) =>
    codeMono(12, height: 18 / 12, color: color);

/// The hand and its words: the same mark in the chat, the list and a toast.
class NeedsMark extends StatelessWidget {
  const NeedsMark(this.label, {super.key, this.style});
  final String label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon('hand', size: 14, color: Desk.needsLabel),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style ??
                  sans(13,
                      height: 18 / 13,
                      weight: W.label,
                      color: Desk.needsLabel)),
        ),
      ]);
}

/// Swallows the repeats of a held key, so holding Enter never answers.
class IgnoreHeldKeys extends StatelessWidget {
  const IgnoreHeldKeys({super.key, required this.child});
  final Widget child;

  static final _press = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (_, e) =>
            e is KeyRepeatEvent && _press.contains(e.logicalKey)
                ? KeyEventResult.handled
                : KeyEventResult.ignored,
        child: child,
      );
}

/// Deny then Approve, with what is known about the answer on their left.
class ApprovalFooter extends StatelessWidget {
  const ApprovalFooter({
    super.key,
    this.state = ApprovalSend.ready,
    required this.onDecide,
    this.onReview,
    this.denyToo = false,
    this.left,
    this.denyFill,
    this.icons = false,
    this.ink,
    this.button,
    this.inkPrimary = false,
    this.start = false,
    this.approveLabel = 'Approve',
  });

  /// Buttons first, at the start: Allow, Deny, then [left] (Always allow).
  final bool start;
  final String approveLabel;

  /// The main button in ink rather than amber, for an ask in the chat.
  final bool inkPrimary;

  final ApprovalSend state;
  final ValueChanged<bool> onDecide;

  /// Set when the whole request is not on show: Approve is not offered.
  final VoidCallback? onReview;

  /// Deny stays beside Review.
  final bool denyToo;
  final Widget? left;
  final Color? denyFill;
  final bool icons;
  final Color? ink;

  /// Draws a button in place of [DeskButton], for a smaller place.
  final Widget Function(String label,
      {bool primary, VoidCallback? onTap, Widget? leading})? button;

  Widget _said(String? icon, Color? tint, String text) => Semantics(
        liveRegion: true,
        child: Row(children: [
          if (icon != null && icons) ...[
            AppIcon(icon, size: 14, color: tint),
            const SizedBox(width: 8),
          ],
          Flexible(
              child: Text(text,
                  style: sans(13,
                      height: 18 / 13, color: ink ?? AppColors.fg1))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final off =
        state == ApprovalSend.sending || state == ApprovalSend.offline;
    Widget btn(String label,
            {bool primary = false, VoidCallback? onTap, Widget? leading}) =>
        button?.call(label, primary: primary, onTap: onTap, leading: leading) ??
        DeskNeedsButton(label,
            primary: primary,
            leading: leading,
            onTap: onTap,
            tall: true,
            ink: inkPrimary);
    final deny = btn('Deny', onTap: off ? null : () => onDecide(false));
    final review = onReview;
    final buttons = [
      if (review == null || denyToo) deny,
      if (review != null)
        btn('Review', primary: true, onTap: review)
      else if (state == ApprovalSend.failedApprove)
        btn('Retry', primary: true, onTap: () => onDecide(true))
      else
        btn(approveLabel,
            primary: true,
            leading: state == ApprovalSend.sending
                ? Spinner(size: 13, color: AppColors.fg1)
                : null,
            onTap: off ? null : () => onDecide(true)),
    ];
    final said = switch (state) {
      ApprovalSend.sending => null,
      ApprovalSend.failedApprove =>
        _said('alert-triangle', AppColors.danger, "Couldn't send your approval"),
      ApprovalSend.failedDeny =>
        _said('alert-triangle', AppColors.danger, "Couldn't send your denial"),
      ApprovalSend.offline => _said('refresh', AppColors.fg3,
          'Reconnecting. Your answer has not been sent.'),
      ApprovalSend.ready => left,
    };
    if (start) {
      final said2 = state == ApprovalSend.ready ? null : said;
      return IgnoreHeldKeys(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ...buttons.reversed,
                    if (left != null && state == ApprovalSend.ready)
                      Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: left!),
                  ]),
              if (said2 != null) ...[const SizedBox(height: 8), said2],
            ]),
      );
    }
    final group = Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: buttons);
    return IgnoreHeldKeys(
      child: largeDesktopText(context)
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (said != null) ...[said, const SizedBox(height: 8)],
              group,
            ])
          : Row(children: [
              Expanded(child: said ?? const SizedBox.shrink()),
              const SizedBox(width: 8),
              group,
            ]),
    );
  }
}

/// An approval outside its chat: three lines of the command at most, and
/// Approve only when those are all of it.
class ApprovalShort extends StatelessWidget {
  const ApprovalShort({
    super.key,
    required this.command,
    required this.whole,
    required this.color,
    required this.gap,
    required this.footer,
    this.lines = 3,
    this.inset = false,
  });

  final String command;
  final bool whole;
  final Color color;
  final double gap;
  final Widget Function(bool canApprove) footer;

  /// The most lines of the command shown.
  final int lines;

  /// Sets the command on a faint panel of its own.
  final bool inset;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) {
        final style = approvalCommandStyle(color);
        const pad = EdgeInsets.symmetric(horizontal: 9, vertical: 6);
        final painter = TextPainter(
          text: TextSpan(text: command, style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: lines,
        )..layout(maxWidth: box.maxWidth - (inset ? pad.horizontal : 0));
        final cut = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (command.isNotEmpty)
                if (inset)
                  Container(
                    padding: pad,
                    decoration: BoxDecoration(
                        color: AppColors.fg1.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(7)),
                    child: Text(command,
                        maxLines: lines,
                        overflow: TextOverflow.ellipsis,
                        style: style),
                  )
                else
                  Text(command,
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      style: style),
              SizedBox(height: gap),
              footer(whole && !cut),
            ]);
      });
}

/// What a chat's approval card says.
typedef ApprovalWords = ({
  String title,
  String reason,
  String command,
  List<String> secrets,
  String? count,
  int at,
});

Widget? approvalProse({
  required DaemonClient? client,
  required Object? meta,
  required String? eventId,
  required String title,
  required String reason,
  MessageItemSurface surface = MessageItemSurface.approval,
}) {
  if (client == null || meta is! List || meta.isEmpty) return null;
  return ChatMessageWithAttachments(
    client: client,
    body: [title, reason].where((s) => s.isNotEmpty).join('\n\n'),
    mine: false,
    eventId: eventId,
    surface: surface,
    meta: meta,
  );
}

/// The approval in its chat, with every word of it. Without [footer] it is a
/// request a newer one replaced, which cannot be answered.
class ApprovalCard extends StatefulWidget {
  const ApprovalCard(
      {super.key,
      required this.words,
      this.client,
      this.meta,
      this.eventId,
      this.surface = MessageItemSurface.approval,
      this.footer,
      this.focusNode,
      this.inStep = false});
  final ApprovalWords words;
  final DaemonClient? client;
  final Object? meta;
  final String? eventId;
  final MessageItemSurface surface;

  /// It sits under the step it holds up, which already says it waits on you.
  final bool inStep;
  final Widget? footer;
  final FocusNode? focusNode;

  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<ApprovalCard>
    with KeyFocusMark, KeyFocusRing {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
        const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  /// Tight, in its steps: one block on the transcript's grid. A dot on the
  /// icon line and the reason in one line, then the command with Allow and
  /// Deny beside it where there is room.
  Widget _tight(ApprovalWords w) {
    final say = w.reason.isNotEmpty ? w.reason.split('\n').first : w.title;
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: true,
      onFocusChange: focusChanged,
      child: Semantics(
        container: true,
        label: 'Needs your approval',
        child: Container(
          foregroundDecoration: deskFocusRing(keyRing, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: kGridIconLeft),
                child: Row(children: [
                  SizedBox(
                    width: 16,
                    height: 18,
                    child: Center(
                      child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                              color: Desk.needsLabel, shape: BoxShape.circle)),
                    ),
                  ),
                  const SizedBox(width: kGridIconGap),
                  Expanded(
                    child: Text(say,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, height: 18 / 12, color: AppColors.fg1)),
                  ),
                  if (w.count != null) ...[
                    const SizedBox(width: 8),
                    Text(w.count!,
                        style: sans(12, height: 18 / 12, color: AppColors.fg3)),
                  ],
                ]),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: kGridText),
                child: LayoutBuilder(builder: (context, box) {
                  final command = w.command.isEmpty
                      ? const SizedBox.shrink()
                      : ApprovalCommand(w.command);
                  final footer = PageAction(child: widget.footer!);
                  return box.maxWidth >= 460 && !w.command.contains('\n')
                      ? Row(children: [
                          Expanded(child: command),
                          const SizedBox(width: 8),
                          footer,
                        ])
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [command, const SizedBox(height: 6), footer]);
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.words;
    final prose = widget.footer == null
        ? null
        : approvalProse(
            client: widget.client,
            meta: widget.meta,
            eventId: widget.eventId,
            surface: widget.surface,
            title: w.title,
            reason: w.reason,
          );
    if (prose == null && kTightChat && widget.inStep && widget.footer != null) {
      return _tight(w);
    }
    final small = sans(12, height: 16 / 12, color: AppColors.fg3);
    final note = sans(13, height: 20 / 13, color: AppColors.fg2);
    final gone = widget.footer == null;
    final many = w.secrets.length > 1;
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: true,
      onFocusChange: focusChanged,
      child: Semantics(
        container: true,
        label: gone ? 'Replaced by a newer request' : 'Needs your approval',
        child: Container(
          // In the steps it is their last row, on their panel; on its own it
          // takes the same soft panel. Never a card of its own.
          decoration: widget.inStep
              ? null
              : BoxDecoration(
                  color: Desk.cardFill, borderRadius: BorderRadius.circular(12)),
          foregroundDecoration: deskFocusRing(keyRing, 12),
          padding: widget.inStep
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: LayoutBuilder(builder: (context, box) {
            final body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (prose != null)
                  Padding(
                      padding: const EdgeInsets.only(left: 24), child: prose)
                else if (w.reason.isNotEmpty && !gone)
                  Padding(
                      padding: const EdgeInsets.only(left: 24),
                      child: Text(w.reason, style: note)),
                if (w.command.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.only(top: 8, left: 24),
                      child: ApprovalCommand(w.command)),
                if (w.secrets.isNotEmpty && !gone)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: AppIcon('lock',
                                  size: 12, color: AppColors.fg3)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                                'Uses your ${many ? 'secrets' : 'secret'} '
                                '${w.secrets.join(', ')}. '
                                '${many ? 'Their values are' : 'Its value is'} '
                                'never shown.',
                                style: sans(12.5,
                                    height: 20 / 12.5,
                                    color: AppColors.fg3)),
                          ),
                        ]),
                  ),
              ],
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // One line, as the step it holds up: a mark, what it wants
                // to do, and that it waits on you.
                Row(children: [
                  // The dot sits where a step's icon does.
                  SizedBox(
                    width: 16,
                    child: Center(
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                            color: gone ? AppColors.fg3 : Desk.needsLabel,
                            shape: BoxShape.circle),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(prose == null ? w.title : 'Needs your OK',
                        style: sans(13, height: 20 / 13, color: AppColors.fg1)),
                  ),
                  if (w.count != null && !gone) ...[
                    const SizedBox(width: 12),
                    Text(w.count!, style: small),
                  ],
                  if (gone) ...[
                    const SizedBox(width: 12),
                    Text('Replaced by a newer request', style: small),
                  ] else if (prose == null) ...[
                    const SizedBox(width: 12),
                    Text('Needs your OK',
                        style: sans(12, height: 16 / 12, color: Desk.needsLabel)),
                  ],
                ]),
                const SizedBox(height: 2),
                if (box.hasBoundedHeight)
                  Flexible(child: SingleChildScrollView(child: body))
                else
                  body,
                if (!gone) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(left: 24),
                    child: PageAction(child: widget.footer!),
                  ),
                ],
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// The whole command. Past eight lines it scrolls, and says so.
class ApprovalCommand extends StatefulWidget {
  const ApprovalCommand(this.text, {super.key});
  final String text;

  @override
  State<ApprovalCommand> createState() => _ApprovalCommandState();
}

class _ApprovalCommandState extends State<ApprovalCommand> {
  final _scroll = ScrollController();

  static const _visible = 8;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final style = approvalCommandStyle(AppColors.fg1);
        int count(double width) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: style),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: math.max(1, width));
          final n = painter.computeLineMetrics().length;
          painter.dispose();
          return n;
        }

        // A faint panel of its own, as on the list's card.
        Widget panel(Widget child) => Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              decoration: BoxDecoration(
                  color: AppColors.fg1.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(9)),
              child: child,
            );
        final text = SelectableText(widget.text, style: style);
        if (count(box.maxWidth - 24) <= _visible) return panel(text);
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              panel(ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: _visible *
                        1.5 *
                        MediaQuery.textScalerOf(context).scale(12)),
                child: RawScrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  thickness: 3,
                  radius: const Radius.circular(2),
                  thumbColor: AppColors.fg1.withValues(alpha: 0.16),
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.only(right: 16),
                        child: text),
                  ),
                ),
              )),
              const SizedBox(height: 6),
              Text(
                  '${count(box.maxWidth - 40)} lines. '
                  'Scroll to read the rest.',
                  style: sans(12, height: 16 / 12, color: AppColors.fg3)),
            ]);
      });
}

/// The standing rule on an approval's left: words until it is pointed at.
class ApprovalAlways extends StatelessWidget {
  const ApprovalAlways(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Transform.translate(
          offset: const Offset(-8, 0),
          child: ReaderPressable(
            label: label,
            onTap: onTap,
            radius: 9,
            hoverFill: Desk.secondaryFill,
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13.5, height: 20 / 13.5, color: AppColors.fg3)),
            ),
          ),
        ),
      );
}

/// A button on an approval or another ask: amber for the one answer that
/// moves the work on, a quiet grey for the rest. [tall] in the chat, small
/// on a card in the list.
class DeskNeedsButton extends StatelessWidget {
  const DeskNeedsButton(this.label,
      {super.key,
      this.primary = false,
      required this.onTap,
      this.leading,
      this.tall = false,
      this.ink = false});
  final String label;
  final bool primary;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool tall;

  /// A primary button in the page's ink, not amber.
  final bool ink;

  @override
  Widget build(BuildContext context) => PageAction(
        child: DeskPress(
          label: label,
          enabled: onTap != null,
          onTap: onTap ?? () {},
          builder: (context, state) {
            final on = onTap != null;
            final fill = !on
                ? AppColors.fg1.withValues(alpha: 0.05)
                : primary
                    ? (ink ? AppColors.fg1 : Desk.amber)
                    : ink
                        ? (state.hover ? Desk.selectedFill : Desk.choiceFill)
                        : AppColors.fg1
                            .withValues(alpha: state.hover ? 0.13 : 0.08);
            final text = !on
                ? AppColors.fg3
                : primary
                    ? (ink ? AppColors.bg : Desk.amberInk)
                    : AppColors.fg1;
            // Light words on a dark fill read heavier than dark words on a
            // light one at the same weight. In the ink pair the light ones
            // step down to 400, so Approve and Send back read as one weight
            // in both themes.
            return Container(
              constraints: BoxConstraints(minHeight: tall ? 32 : 28),
              padding: EdgeInsets.symmetric(horizontal: tall ? 13 : 11),
              decoration: BoxDecoration(
                  color: primary && on && state.hover
                      ? fill.fade(0.88)
                      : fill,
                  borderRadius:
                      BorderRadius.circular(Desk.buttonRadius(tall ? 32 : 28))),
              foregroundDecoration: deskFocusRing(
                  state.focus, Desk.buttonRadius(tall ? 32 : 28),
                  outside: primary),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (leading != null) ...[leading!, const SizedBox(width: 6)],
                Text(label,
                    style: sans(tall ? 13.5 : 13,
                            height: tall ? 20 / 13.5 : 18 / 13,
                            color: text)
                        .copyWith(
                            fontWeight: ink &&
                                    text.computeLuminance() >
                                        fill.computeLuminance()
                                ? FontWeight.w400
                                : FontWeight.w500)),
              ]),
            );
          },
        ),
      );
}

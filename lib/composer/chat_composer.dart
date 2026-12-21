import '../desk_prefs.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ambient/live_caption.dart';
import '../motion.dart';
import '../platform.dart';
import '../theme.dart';
import 'composer_card.dart';
import 'voice_note.dart';

/// Desktop transcript column; the composer card uses the same measure.
/// The chat column's cap on desktop, as picked under Text width in Settings.
double get kChatMeasure => DeskPrefs.instance.chatMeasure;
double get kDesktopComposerWidth => kChatMeasure;

/// The one composer for session chats, agent threads and group threads, on
/// phone and desktop: field, attach, voice note, send and stop, docked with
/// the same spacing everywhere. Screens pass their own extras as slots.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.input,
    required this.focus,
    required this.hint,
    required this.voice,
    required this.onSend,
    required this.canSend,
    required this.hasDraft,
    this.listen,
    required this.onAttach,
    this.onAttachFrom,
    this.attach,
    this.deskAttach,
    this.deskRecipient,
    this.onStop,
    this.onSteer,
    this.running = false,
    this.sending = false,
    this.recipient = '',
    this.onRecordMore,
    this.above = const [],
    this.attachments,
    this.banner,
    this.fieldKey,
    this.cardKey,
    this.shortcuts,
    this.fieldWrapper,
    this.contentInsertion,
    this.trailing,
    this.deskModel,
    this.deskCold,
    this.deskHint,
    this.deskUsage,
    this.highlight = false,
    this.attentionExclude,
    this.besideCard,
    this.hintColor,
    this.quietCapsule = false,
  });

  final TextEditingController input;
  final FocusNode focus;
  final String hint;
  final VoiceNoteController voice;
  final VoidCallback onSend;

  /// Whether Send would send now; [hasDraft] is text or attachments typed.
  /// Read on every rebuild, which [input], [voice] and [listen] trigger.
  final ValueGetter<bool> canSend;
  final ValueGetter<bool> hasDraft;
  final Listenable? listen;

  /// Default attach button action; [attach] replaces the phone button.
  final VoidCallback onAttach;

  /// Phone attach with the tapped button as anchor, for the anchored menu.
  final void Function(BuildContext anchor)? onAttachFrom;
  final Widget? attach;

  /// Desktop-specific attach control; [attach] remains the phone slot.
  final Widget? deskAttach;

  /// Recipient label or chip immediately left of the desktop action button.
  final Widget? deskRecipient;

  /// Stop is offered while [running]; [onSteer] is the long-press send.
  final VoidCallback? onStop;
  final VoidCallback? onSteer;
  final bool running;
  final bool sending;

  /// Who a voice note is for, named on the desktop recorder.
  final String recipient;

  /// Attach this take and record another; defaults to the controller's own.
  final VoidCallback? onRecordMore;

  /// Rows stacked above the attachments and card: tray, dock, queue, mentions.
  final List<Widget> above;
  final Widget? Function()? attachments;
  final Widget? banner;
  final Key? fieldKey;
  final Key? cardKey;
  final Map<ShortcutActivator, VoidCallback>? shortcuts;

  /// Wraps the desktop field, for slash-menu keys.
  final Widget Function(Widget field)? fieldWrapper;
  final ContentInsertionConfiguration? contentInsertion;
  final Widget Function(bool compact)? trailing;
  final Widget? deskModel;
  final Widget? deskCold;
  final Widget? Function()? deskHint;

  /// Context usage, shown at the right of the line under the card.
  final Widget? deskUsage;
  final bool highlight;
  final String? attentionExclude;

  /// Optional control anchored beside the composer pill.
  final Widget? besideCard;
  final Color? hintColor;

  /// Variant C transcript capsule (agent/group chats): flat s2 with a
  /// hairline edge, tonal attach and mic, a bright 48pt send end-cap.
  final bool quietCapsule;

  Map<ShortcutActivator, VoidCallback> get _bindings =>
      shortcuts ??
      {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (!kMobile && canSend()) onSend();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): onSend,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): onSend,
      };

  void _submit() {
    if (canSend()) onSend();
  }

  Widget _phoneCard() => ComposerCard(
        highlight: highlight,
        quiet: quietCapsule,
        text: input,
        banner: banner,
        field: CallbackShortcuts(
          bindings: _bindings,
          child: TextField(
            key: fieldKey,
            controller: input,
            focusNode: focus,
            contentInsertionConfiguration: contentInsertion,
            minLines: 1,
            maxLines: 8,
            cursorColor: AppColors.accent,
            onSubmitted: (_) => _submit(),
            style: ComposerCard.fieldStyle,
            // A fixed strut keeps the line box the same for hint and text, so
            // Geist's ascent never nudges the baseline off the icons' centre.
            strutStyle: StrutStyle(
                fontSize: C7.field,
                height: C7.line / C7.field,
                forceStrutHeight: true,
                leading: 0),
            textAlignVertical: TextAlignVertical.center,
            decoration: ComposerCard.decoration(hint,
                style: ComposerCard.fieldStyle, hintColor: hintColor),
          ),
        ),
        attach: attach ??
            Builder(
              builder: (btn) => ComposerIconButton('plus',
                  tooltip: 'Attach',
                  onTap: onAttachFrom == null
                      ? onAttach
                      : () => onAttachFrom!(btn),
                  fill: _tonal ? AppColors.surface3 : null,
                  target: _tonal ? 48 : null,
                  color: _tonal ? AppColors.fg1 : null),
            ),
        trailing: trailing,
        mic: kCanRecord
            ? ComposerBareButton('mic',
                label: 'Record',
                onTap: () => unawaited(voice.toggleRecording()),
                size: _tonal ? 18 : 19,
                fill: _tonal ? AppColors.surface3 : null,
                color: _tonal ? AppColors.fg1 : null,
                target: _tonal ? 48 : null)
            : null,
        send: _phoneAction(),
      );

  bool get _tonal => quietCapsule;

  /// One button that is mic, send or stop, with a bare mic beside stop so
  /// voice stays one tap away while the agent runs.
  Widget _phoneAction() {
    final stop = running && onStop != null && !hasDraft();
    final on = stop || canSend();
    // Board: the mic rides the field; send is its own always-there button.
    return GestureDetector(
      onLongPress: running && canSend() ? onSteer : null,
      child: ComposerSendButton(
        enabled: on,
        sending: sending,
        stop: stop,
        onTap: stop ? onStop : (canSend() ? onSend : null),
        quiet: quietCapsule,
      ),
    );
  }

  Widget _deskCard(Widget? attachmentBar) {
    Widget field = TextField(
      controller: input,
      focusNode: focus,
      contentInsertionConfiguration: kMobile ? contentInsertion : null,
      minLines: 1,
      maxLines: 4,
      cursorWidth: 1.5,
      cursorColor: AppColors.fg1,
      onSubmitted: (_) => _submit(),
      style: DeskComposerCard.fieldStyle,
      decoration: DeskComposerCard.decoration(hint),
    );
    if (fieldWrapper != null) field = fieldWrapper!(field);
    return DeskComposerCard(
      attentionExclude: attentionExclude,
      highlight: highlight,
      focus: focus,
      attachments: attachmentBar,
      field: CallbackShortcuts(bindings: _bindings, child: field),
      attach: deskAttach ??
          DeskIconButton('plus',
              tooltip: 'Attach',
              onTap: onAttach,
              iconSize: 14,
              color: AppColors.fg2),
      model: deskModel,
      cold: deskCold,
      hint: deskHint?.call(),
      recipient: deskRecipient,
      usage: deskUsage,
      // The mic always sits beside send, as its own button.
      mic: kCanRecord
          ? DeskIconButton('mic',
              tooltip: 'Record',
              onTap: () => unawaited(voice.toggleRecording()),
              iconSize: 14,
              color: AppColors.fg3)
          : null,
      action: _deskAction(),
    );
  }

  /// Desktop has one 28×28 action. It is mic when empty, send when armed,
  /// stop while the turn runs, and a spinner while a stop/send is in flight.
  Widget _deskAction() {
    if (sending) {
      return DeskActionButton(
          icon: 'arrow-up', tooltip: 'Sending', busy: true, onTap: null);
    }
    if (running && onStop != null) {
      return DeskActionButton(
          icon: 'stop', tooltip: 'Stop', soft: true, onTap: onStop);
    }
    if (canSend()) {
      return DeskActionButton(
          icon: 'arrow-up', tooltip: 'Send', on: true, onTap: onSend);
    }
    // Nothing typed yet: send waits, greyed; the mic is beside it.
    return DeskActionButton(
        icon: 'arrow-up', tooltip: 'Send', on: false, onTap: null);
  }

  /// Space under the phone pill: [rest] with no keyboard, 8 above it, and
  /// in between while the keyboard slides, in step with it.
  static double _dockGap(double keyboard, double rest) {
    final t = (keyboard / 120).clamp(0.0, 1.0);
    return rest + (8 - rest) * t;
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    // Follows Text width in Settings as it changes.
    return ListenableBuilder(
      listenable: DeskPrefs.instance,
      // The system already moves the keyboard inset a frame at a time, so
      // the composer follows it directly; easing it again made the box lag
      // behind the keyboard and cover it while it opened.
      builder: (context, _) => Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            // The gutter sits outside the column so it lines up with the rows.
            constraints: BoxConstraints(
                maxWidth: kMobile
                    ? double.infinity
                    : kDesktopComposerWidth + 2 * S.s20),
            child: LiveCaptionAnchor(
              padding: EdgeInsets.fromLTRB(
                  kMobile ? 12 : S.s20,
                  S.s8,
                  kMobile ? 12 : S.s20,
                  // Board: the phone composer floats 26 off the bottom edge.
                  // Over the keyboard it sits 8 off; the gap eases between
                  // the two as the keyboard moves, so it never snaps.
                  kMobile
                      ? _dockGap(keyboard, math.max(26.0, mq.padding.bottom - 8))
                      : 18),
              child: ListenableBuilder(
                listenable: Listenable.merge([voice, input, listen]),
                builder: (context, _) {
                  final recording = voice.isActive;
                  final attachmentBar = attachments?.call();
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Rows over the card (mentions, queue, reply, files)
                      // open and close by growing from the card's top edge.
                      AnimatedSize(
                        duration: Motion.base,
                        curve: Motion.enter,
                        alignment: Alignment.bottomCenter,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...above,
                            // The reply banner is the desktop strip directly
                            // above the card; phone keeps it inside the pill.
                            if (!kMobile && banner != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: banner),
                              ),
                            // Phone attachments sit above the pill; desktop
                            // attachment rows are chips inside the card.
                            if (kMobile && attachmentBar != null) attachmentBar,
                          ],
                        ),
                      ),
                      Swap(
                        stateKey: recording ? 'recorder' : 'composer',
                        alignment: Alignment.bottomCenter,
                        child: recording
                            ? VoiceNoteRecorderStrip(
                                controller: voice,
                                sending: sending,
                                recipient: recipient,
                                onSend: onSend,
                                onMore: onRecordMore ??
                                    () => unawaited(voice.recordMore()),
                              )
                            : besideCard != null
                                ? Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      besideCard!,
                                      SizedBox(width: S.s8),
                                      Expanded(
                                        child: KeyedSubtree(
                                          key: cardKey,
                                          child: kMobile
                                              ? _phoneCard()
                                              : _deskCard(attachmentBar),
                                        ),
                                      ),
                                    ],
                                  )
                                : KeyedSubtree(
                                    key: cardKey,
                                    child: kMobile
                                        ? _phoneCard()
                                        : _deskCard(attachmentBar)),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

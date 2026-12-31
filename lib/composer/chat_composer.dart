import '../desk_prefs.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ambient/live_caption.dart';
import '../desktop_pick.dart' show maxMessageAttachments;
import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../motion.dart';
import '../platform.dart';
import '../theme.dart';
import 'composer_attachments.dart' show ComposerAttachmentController;
import 'composer_card.dart';
import 'desk_plus_menu.dart';
import 'attachment_tile.dart';
import 'composer_wait_line.dart';
import 'voice_note.dart';

/// Desktop transcript column; the composer card uses the same measure.
/// The chat column's cap on desktop, as picked under Text width in Settings.
double get kChatMeasure => DeskPrefs.instance.chatMeasure;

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
    this.onAttachPhotos,
    this.items,
    this.onAttachFrom,
    this.attach,
    this.deskAttach,
    this.deskModel,
    this.onStop,
    this.onSteer,
    this.running = false,
    this.sending = false,
    this.fileCount = 0,
    this.uploading = false,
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
    this.deskNotes = const [],
    this.highlight = false,
    this.attentionExclude,
    this.besideCard,
    this.hintColor,
    this.quietCapsule = false,
    this.offline = false,
    this.stopping = false,
    this.fileProblem,
    this.notSent = '',
    this.lastSent,
  });

  /// What goes with the message; the desktop plus menu adds to it.
  final ComposerAttachmentController? items;

  /// Why the message in the box did not go out. Desktop only.
  final String notSent;

  /// Desktop: the newest message of yours, which Up brings back to an empty box.
  final ValueGetter<String>? lastSent;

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

  /// Desktop: Photos in the + menu, for a chat that can pick images alone.
  final VoidCallback? onAttachPhotos;

  /// Phone attach with the tapped button as anchor, for the anchored menu.
  final void Function(BuildContext anchor)? onAttachFrom;
  final Widget? attach;

  /// Desktop-specific attach control; [attach] remains the phone slot.
  final Widget? deskAttach;

  /// Desktop: the session's inference profile, beside mic and send.
  final Widget Function(bool compact)? deskModel;

  /// Stop is offered while [running]; [onSteer] is the phone's long-press send
  /// and the desktop's second shortcut.
  final VoidCallback? onStop;
  final VoidCallback? onSteer;
  final bool running;
  final bool sending;
  final int fileCount;
  final bool uploading;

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

  /// See [DeskComposerCard.notes].
  final List<Widget> deskNotes;
  final bool highlight;
  final String? attentionExclude;

  /// Optional control anchored beside the composer pill.
  final Widget? besideCard;
  final Color? hintColor;

  /// Variant C transcript capsule (agent/group chats): flat s2 with a
  /// hairline edge, tonal attach and mic, a bright 48pt send end-cap.
  final bool quietCapsule;

  /// Desktop: nothing can be sent. The screen says so in [above].
  final bool offline;

  /// Desktop: Stop was pressed and the turn has not ended yet.
  final bool stopping;

  /// Desktop: why the attached files stop the message from being sent.
  final ValueGetter<String?>? fileProblem;

  /// Desktop: the one line over the card. What stops the message comes before
  /// what it answers.
  Widget? _notice() {
    if (highlight) {
      return const ComposerWaitLine(
          key: ValueKey('composer-drop'),
          icon: 'upload',
          text: 'Drop to attach');
    }
    if (offline) return null;
    final problem = fileProblem?.call();
    if (problem != null) {
      return ComposerWaitLine(
          key: const ValueKey('composer-file-problem'),
          icon: 'alert-circle',
          text: problem);
    }
    if (notSent.isNotEmpty && hasDraft()) {
      return ComposerWaitLine(
          key: const ValueKey('composer-not-sent'),
          icon: 'alert-circle',
          text: 'Not sent. $notSent');
    }
    if (fileCount >= maxMessageAttachments) {
      return const ComposerWaitLine(
          key: ValueKey('composer-file-limit'),
          icon: 'alert-circle',
          text: 'Attachment limit reached. Remove a file to add another.');
    }
    return banner;
  }

  Map<ShortcutActivator, VoidCallback> get _bindings =>
      shortcuts ??
      {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (!kMobile && (canSend() || uploading)) onSend();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): onSend,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): onSend,
        // Choose files, as the + menu says.
        if (!kMobile)
          SingleActivator(LogicalKeyboardKey.keyU,
              meta: kMacOS, control: !kMacOS): onAttach,
      };

  void _submit() {
    if (canSend()) onSend();
  }

  Widget _phoneCard({Widget? files}) => ComposerCard(
        files: files,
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

  void _recall(String text) => input.value = TextEditingValue(
      text: text, selection: TextSelection.collapsed(offset: text.length));

  Widget _deskCard({Widget? files}) {
    Widget field = TextField(
      controller: input,
      focusNode: focus,
      minLines: 1,
      maxLines: null,
      cursorWidth: 1.5,
      cursorColor: AppColors.fg1,
      onSubmitted: (_) => _submit(),
      style: DeskComposerCard.fieldStyle,
      decoration: DeskComposerCard.decoration(stopping ? 'Stopping' : hint),
    );
    if (fieldWrapper != null) field = fieldWrapper!(field);
    final stop = running && onStop != null && !hasDraft();
    final last = input.text.isEmpty ? lastSent?.call() ?? '' : '';
    return DeskComposerCard(
      files: files,
      field: CallbackShortcuts(bindings: {
        ..._bindings,
        // Anywhere else Up moves the caret.
        if (last.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _recall(last),
      }, child: field),
      attach: deskAttach ??
          DeskComposerPlusButton(
              items: items,
              onFile: onAttach,
              onPhoto: onAttachPhotos,
              enabled: !offline),
      model: deskModel,
      notes: deskNotes,
      mic: kCanRecord
          ? ReaderIconButton('mic',
              tooltip: 'Record',
              size: 30,
              iconSize: 17,
              onTap: () => unawaited(voice.toggleRecording()))
          : null,
      action: DeskSendButton(
        busy: sending,
        stop: stop,
        steers: running && onSteer != null,
        onTap: offline
            ? null
            : stop
                ? (stopping ? null : onStop)
                : canSend() && fileProblem?.call() == null
                    ? onSend
                    : null,
      ),
    );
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
                maxWidth: kMobile ? double.infinity : kChatMeasure + 2 * 24),
            child: LiveCaptionAnchor(
              padding: EdgeInsets.fromLTRB(
                  kMobile ? 12 : 24,
                  S.s8,
                  kMobile ? 12 : 24,
                  // Board: the phone composer floats 26 off the bottom edge.
                  // Over the keyboard it sits 8 off; the gap eases between
                  // the two as the keyboard moves, so it never snaps.
                  kMobile
                      ? _dockGap(
                          keyboard, math.max(26.0, mq.padding.bottom - 8))
                      : 18),
              child: ListenableBuilder(
                listenable: Listenable.merge([voice, input, listen]),
                builder: (context, _) {
                  final recording = voice.isActive;
                  final tray = attachments?.call();
                  final attachmentBar = tray == null || kMobile
                      ? tray
                      : AttachmentField(focus: focus, child: tray);
                  final notice = kMobile ? null : _notice();
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Rows over the card (mentions, queue, reply, files)
                      // open and close by growing from the card's top edge.
                      AnimatedSize(
                        duration:
                            reduceMotion(context) ? Duration.zero : Motion.base,
                        curve: Motion.enter,
                        alignment: Alignment.bottomCenter,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...above,
                            // The reply banner is the desktop strip directly
                            // above the card; phone keeps it inside the pill.
                            if (notice != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: notice),
                              ),
                            // Phone: the files sit inside the card, above the
                            // words; over the recorder they stay above it.
                            if (attachmentBar != null && recording)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: attachmentBar),
                          ],
                        ),
                      ),
                      Swap(
                        stateKey: recording ? 'recorder' : 'composer',
                        alignment: Alignment.bottomCenter,
                        child: recording
                            ? VoiceNoteRecorderStrip(
                                controller: voice,
                                atLimit: fileCount >= 8,
                                sending: sending,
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
                                              ? _phoneCard(files: attachmentBar)
                                              : _deskCard(files: attachmentBar),
                                        ),
                                      ),
                                    ],
                                  )
                                : KeyedSubtree(
                                    key: cardKey,
                                    child: kMobile
                                        ? _phoneCard(files: attachmentBar)
                                        : _deskCard(files: attachmentBar)),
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

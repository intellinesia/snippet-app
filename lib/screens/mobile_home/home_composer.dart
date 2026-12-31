import 'dart:async';
import 'dart:convert';

import '../../composer/message_item_strip.dart';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../composer/chat_composer.dart';
import '../../composer/composer_attachments.dart';
import '../../composer/composer_card.dart' show ComposerIconButton;
import '../../composer/voice_note.dart';
import '../../drafts.dart';
import '../../mobile_kit.dart' show kAndroidLook;
import '../../mochi.dart';
import '../../plain_error.dart';
import '../../tap_detector.dart';
import '../../widgets.dart';

/// The shared floating composer on the phone home and the managed view. It
/// sends to one agent; [onSent] fires after the message is accepted.
class HomeComposer extends StatefulWidget {
  const HomeComposer({
    super.key,
    required this.client,
    required this.agentId,
    required this.agentName,
    required this.hint,
    required this.onPlus,
    this.onSent,
    this.onOpenChat,
    this.openOnFocus = false,
  });

  final DaemonClient client;
  final String agentId;
  final String agentName;
  final String hint;

  /// "+" is new session, agent or group; the anchor is the button's context.
  final void Function(BuildContext anchor) onPlus;
  final VoidCallback? onSent;

  /// Opens the target agent's chat directly without sending a message.
  final VoidCallback? onOpenChat;

  /// Tapping the field opens the chat instead of typing here, so the thread
  /// (with its keyboard and Back) is where the message gets written.
  final bool openOnFocus;

  @override
  State<HomeComposer> createState() => _HomeComposerState();
}

class _HomeComposerState extends State<HomeComposer> {
  final _input = MessageItemInput();
  final FocusNode _focus = FocusNode();
  bool _sending = false;

  late final ComposerAttachmentController _attachments =
      ComposerAttachmentController(
        takesItems: true,
    client: widget.client,
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
  );

  late final VoiceNoteController _voice = VoiceNoteController(
    client: widget.client,
    filePrefix: 'snippet-home-voice',
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
    onConfirmTake: (bytes, name) => _attachments.attachRecordedTake(bytes, name, _voice.uploadTake),
  );

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (!widget.openOnFocus || !_focus.hasFocus) return;
    _focus.unfocus();
    _openChat();
  }

  /// Hands any typed text to the thread's composer as its draft.
  void _openChat() {
    final open = widget.onOpenChat;
    if (open == null) return;
    final text = _input.text;
    if (widget.agentId == 'lead' && text.trim().isNotEmpty) {
      Drafts.instance.save(
          Drafts.keyFor(widget.client.baseUrl, 'lead'),
          Draft(text: text));
      _input.clear();
    }
    open();
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _input.dispose();
    _focus.dispose();
    _attachments.dispose();
    _voice.dispose();
    super.dispose();
  }

  String? _retryFingerprint;
  String? _retryKey;

  Future<void> _send() async {
    if (_sending || !_attachments.checkSendable()) return;
    if (_voice.isRecording) await _voice.stop();
    if (_voice.hasTake) {
      if (!await _voice.confirmTake((bytes, name) => _attachments.attachRecordedTake(bytes, name, _voice.uploadTake))) {
        return;
      }
    }
    if (!mounted || !_attachments.checkSendable()) return;
    final body = _attachments.bodyWith(_input.text);
    if (!_attachments.checkMessage(body)) return;
    final files = _attachments.outgoing(body);
    if (body.isEmpty && files.isEmpty) return;
    final fingerprint = jsonEncode([
      widget.agentId,
      body,
      [for (final f in files) f.toSend()]
    ]);
    if (fingerprint != _retryFingerprint) {
      _retryFingerprint = fingerprint;
      _retryKey = 'local-${DateTime.now().microsecondsSinceEpoch}';
    }
    setState(() => _sending = true);
    try {
      await widget.client.sendAgentMessage(
        toAgentId: widget.agentId,
        body: body,
        idempotencyKey: _retryKey!,
        attachments: files,
      );
      if (!mounted) return;
      _retryFingerprint = null;
      _input.clear();
      _attachments.clear();
      unawaited(_voice.discard());
      widget.onSent?.call();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget? _openButton() {
    final open = widget.onOpenChat;
    if (open == null) return null;
    final label = '${widget.agentName}, open chat';
    return Tooltip(
      message: widget.agentName,
      child: Semantics(
        button: true,
        label: label,
        child: ExcludeSemantics(
          child: TapDetector(
            key: ValueKey('home-open-${widget.agentId}'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              tapHaptic();
              _openChat();
            },
            child: SizedBox(
              width: kAndroidLook ? 48 : 44,
              height: kAndroidLook ? 48 : 44,
              child: Center(child: AgentMochi(widget.agentId, size: 30)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final openBtn = _openButton();
    final plus = Builder(
      builder: (ctx) => ComposerIconButton('plus',
          tooltip: 'New session, agent or group',
          onTap: () => widget.onPlus(ctx)),
    );
    return ChatComposer(
      input: _input,
      focus: _focus,
      hint: widget.hint,
      // Same quiet capsule as every chat, so the Lead composer on the home
      // matches the one inside a chat.
      quietCapsule: true,
      voice: _voice,
      listen: _attachments,
      attachments: () => _attachments.isNotEmpty
          ? _attachments.buildBar(context,
              input: _input, onInsertText: (t) => appendToInput(_input, t))
          : null,
      attach: openBtn == null
          ? plus
          : Row(mainAxisSize: MainAxisSize.min, children: [openBtn, plus]),
      onAttach: () => unawaited(_attachments.pickFromSheet(context)),
      sending: _sending,
      hasDraft: () => _input.text.trim().isNotEmpty || _attachments.isNotEmpty,
      canSend: () =>
          (_input.text.trim().isNotEmpty ||
              _attachments.isNotEmpty ||
              _voice.isActive) &&
          !_sending && !_attachments.isUploading,
      onSend: () => unawaited(_send()),
    );
  }
}



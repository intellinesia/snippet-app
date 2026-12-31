import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../widgets.dart';
import 'canvas_client.dart';
import '../composer/message_item_section.dart' show MessageItemInput;
import 'canvas_threads.dart' show CanvasThread;
import 'canvas_desk.dart' show CanvasDraft, canvasCommentBody;
import 'canvas_models.dart';

/// A pin's conversation: the note, the agent reply, what changed, and the
/// decision (Approve or Revert).
class PinThreadView extends StatelessWidget {
  const PinThreadView({
    super.key,
    required this.pin,
    required this.frameTitle,
    required this.client,
    required this.onApprove,
    this.beforeRev,
    this.afterRev,
    this.onRevert,
    this.revertBusy = false,
    this.onPostReply,
    this.draft,
  });

  /// Keeps an unsent reply across a closed sheet.
  final CanvasDraft? draft;

  final CanvasPin pin;
  final String frameTitle;
  final CanvasClient? client;
  final Future<void> Function() onApprove;

  /// Frame revisions to compare; null hides the before and after row.
  final int? beforeRev;
  final int? afterRev;

  /// Reverts the latest step that changed this frame since the pin.
  final VoidCallback? onRevert;
  final bool revertBusy;

  /// Posts a follow-up instruction/reply using the existing pin patch API.
  final Future<void> Function(String text)? onPostReply;

  @override
  Widget build(BuildContext context) {
    final reply = pin.reply?.trim() ?? '';
    final who = pin.author.isNotEmpty ? pin.author : 'You';
    final when = pin.createdAt != null
        ? ' · ${formatCanvasRelativeTime(pin.createdAt!)}'
        : '';
    final content = ListView(
      padding: EdgeInsets.all(kMobile ? S.s16 : S.s12),
      children: [
        Container(
          padding: EdgeInsets.all(S.s12),
          decoration: BoxDecoration(
            color: kMobile ? AppColors.surface2 : Grouped.card,
            borderRadius:
                BorderRadius.circular(kMobile ? R.md : Grouped.radiusEnd),
            border: kMobile ? null : Border.all(color: Grouped.cardBorder),
          ),
          child: canvasCommentBody(
              CanvasThread(pin).opener, draft?.attachments?.client,
              plain: Text(pin.text,
                  style: sans(13,
                      color: Color.lerp(AppColors.fg1, AppColors.fg2, 0.3)))),
        ),
        Padding(
          padding: EdgeInsets.only(top: S.s4, bottom: S.s12),
          child: Text('$who$when', style: sans(12, color: AppColors.fg3)),
        ),
        if (reply.isNotEmpty) ...[
          Row(
            children: [
              Text('Replies',
                  style: sans(13, weight: W.label, color: PaneRow.labelOn)),
              const Spacer(),
              AppIcon('check', size: 13, color: AppColors.fg3),
              SizedBox(width: S.s4),
              Text(pin.isResolved ? 'Resolved' : 'Open',
                  style: sans(12, color: AppColors.fg3)),
            ],
          ),
          SizedBox(height: S.s4),
          if (CanvasThread(pin).messages.skip(1) case final said
              when said.any((m) => m.meta != null))
            for (final m in said)
              Padding(
                padding: EdgeInsets.only(bottom: S.s8),
                child: canvasCommentBody(m, draft?.attachments?.client,
                    showAuthor: true,
                    plain: Text('${m.author}: ${m.text}',
                        style: sans(13, height: 1.4, color: AppColors.fg2))),
              )
          else
            Text(reply, style: sans(13, height: 1.4, color: AppColors.fg2)),
        ] else
          Text(
            pin.isResolved
                ? 'Resolved without an agent reply.'
                : 'Waiting for an agent to reply.',
            style: sans(12, color: AppColors.fg3),
          ),
        if (beforeRev != null && afterRev != null && client != null) ...[
          SizedBox(height: S.s16),
          Row(
            children: [
              Expanded(
                child: _Compare(
                  label: 'Before · r$beforeRev',
                  client: client!,
                  frameId: pin.frameId,
                  rev: beforeRev!,
                ),
              ),
              SizedBox(width: S.s8),
              Expanded(
                child: _Compare(
                  label: 'After · r$afterRev',
                  client: client!,
                  frameId: pin.frameId,
                  rev: afterRev!,
                ),
              ),
            ],
          ),
        ],
        SizedBox(height: S.s16),
        Container(
          padding: EdgeInsets.all(S.s12),
          decoration: BoxDecoration(
            color: kMobile ? AppColors.surface2 : Grouped.card,
            borderRadius:
                BorderRadius.circular(kMobile ? R.md : Grouped.radiusEnd),
            border: Border.all(
                color: kMobile ? AppColors.border : Grouped.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('The agent receives',
                  style: sans(12, weight: W.label, color: AppColors.fg3)),
              SizedBox(height: S.s4),
              Text(
                'frame $frameTitle\n'
                '${pin.elId != null ? 'element ${pin.elId}\n' : ''}'
                'text "${_clip(pin.text)}"',
                style: mono(12, height: 1.5, color: AppColors.fg3),
              ),
            ],
          ),
        ),
        SizedBox(height: S.s16),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: kMobile ? 44 : 32,
                child: FilledButton(
                  onPressed: () => onApprove(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.accentFg,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(kMobile ? R.sm : R.of(7)),
                    ),
                  ),
                  child: Text(pin.isResolved ? 'Reopen' : 'Approve',
                      style:
                          sans(13, weight: W.label, color: AppColors.accentFg)),
                ),
              ),
            ),
            if (onRevert != null) ...[
              SizedBox(width: S.s8),
              Expanded(
                child: SizedBox(
                  height: kMobile ? 44 : 32,
                  child: OutlinedButton(
                    onPressed: revertBusy ? null : onRevert,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color:
                              kMobile ? AppColors.border : Grouped.cardBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(kMobile ? R.sm : R.of(7)),
                      ),
                    ),
                    child: BusyLabel('Revert', busy: revertBusy,
                        style:
                            sans(13, weight: W.label, color: PaneRow.labelOn)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
    return Column(children: [
      Expanded(child: content),
      if (onPostReply != null)
        _PinReplyComposer(onPost: onPostReply!, draft: draft),
    ]);
  }

  static String _clip(String t) =>
      t.length > 40 ? '${t.substring(0, 40)}...' : t;
}

class _PinReplyComposer extends StatefulWidget {
  const _PinReplyComposer({required this.onPost, this.draft});

  final CanvasDraft? draft;

  final Future<void> Function(String text) onPost;

  @override
  State<_PinReplyComposer> createState() => _PinReplyComposerState();
}

class _PinReplyComposerState extends State<_PinReplyComposer> {
  late final TextEditingController _controller =
      MessageItemInput(text: widget.draft?.text)
        ..addListener(() => widget.draft?.text = _controller.text);
  bool _sending = false;
  bool _failed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (_sending || !(widget.draft?.check(text) ?? text.isNotEmpty)) return;
    setState(() {
      _sending = true;
      _failed = false;
    });
    try {
      await widget.onPost(text);
      widget.draft?.text = '';
      if (mounted) _controller.clear();
    } catch (_) {
      // The owning screen surfaces the failure; keep the draft intact.
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = !kMobile;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _submit,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _submit,
      },
      child: Container(
        padding:
            EdgeInsets.fromLTRB(S.s12, S.s8, S.s12, kMobile ? S.s12 : S.s8),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface1 : PaneRow.plate,
          border: Border(
            top: BorderSide(
                color: kMobile ? AppColors.border : AppColors.paneLine),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Reply to pin',
                style: sans(11, weight: W.label, color: AppColors.fg3)),
            SizedBox(height: S.s6),
            if (_failed && kMobile) ...[
              Text("Couldn't post the reply. Your words are kept.",
                  style: sans(13, color: AppColors.fault)),
              SizedBox(height: S.s6),
            ],
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: compact ? 2 : 3,
                  textInputAction: TextInputAction.newline,
                  style: sans(12, color: AppColors.fg1),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Write a reply. @mention people or frames.',
                    hintStyle: sans(12, color: AppColors.fg3),
                    filled: true,
                    fillColor: kMobile ? AppColors.surface2 : Grouped.card,
                    contentPadding: EdgeInsets.all(S.s8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                          kMobile ? R.sm : Grouped.radiusEnd),
                      borderSide: BorderSide(
                          color:
                              kMobile ? AppColors.border : Grouped.cardBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                          kMobile ? R.sm : Grouped.radiusEnd),
                      borderSide: BorderSide(
                          color:
                              kMobile ? AppColors.border : Grouped.cardBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                          kMobile ? R.sm : Grouped.radiusEnd),
                      borderSide: BorderSide(color: AppColors.accentLine),
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              SizedBox(width: S.s8),
              SizedBox(
                height: compact ? 32 : 44,
                child: FilledButton(
                  onPressed: _sending ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.accentFg,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(kMobile ? R.sm : R.of(7)),
                    ),
                  ),
                  child: BusyLabel(_failed && kMobile ? 'Retry' : 'Post',
                      busy: _sending,
                      style:
                          sans(12, weight: W.label, color: AppColors.accentFg)),
                ),
              ),
            ]),
            if (widget.draft case final draft?)
              draft.editor(_controller, busy: _sending),
            if (compact) ...[
              SizedBox(height: S.s4),
              Text('Cmd/Ctrl+Enter to post',
                  style: sans(10, color: AppColors.fg3)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Compare extends StatelessWidget {
  const _Compare({
    required this.label,
    required this.client,
    required this.frameId,
    required this.rev,
  });

  final String label;
  final CanvasClient client;
  final String frameId;
  final int rev;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: sans(12, color: AppColors.fg3)),
          SizedBox(height: S.s4),
          CanvasRevThumb(client: client, frameId: frameId, rev: rev),
        ],
      );
}

/// Small frame thumbnail at a given revision, fetched once through the
/// canvas client and decoded at thumbnail size.
class CanvasRevThumb extends StatefulWidget {
  const CanvasRevThumb({
    super.key,
    required this.client,
    required this.frameId,
    required this.rev,
  });

  final CanvasClient client;
  final String frameId;
  final int rev;

  @override
  State<CanvasRevThumb> createState() => _CanvasRevThumbState();
}

class _CanvasRevThumbState extends State<CanvasRevThumb> {
  late Future<Uint8List> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _load();
  }

  @override
  void didUpdateWidget(CanvasRevThumb old) {
    super.didUpdateWidget(old);
    if (old.frameId != widget.frameId ||
        old.rev != widget.rev ||
        old.client != widget.client) {
      _bytes = _load();
    }
  }

  Future<Uint8List> _load() =>
      widget.client.fetchThumbPng(widget.frameId, 0.5, rev: widget.rev);

  @override
  Widget build(BuildContext context) => Container(
        height: 96,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface2 : Grouped.card,
          borderRadius:
              BorderRadius.circular(kMobile ? R.sm : Grouped.radiusEnd),
          border: Border.all(
              color: kMobile ? AppColors.border : Grouped.cardBorder),
        ),
        child: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, snap) {
            if (snap.hasData) {
              return Image.memory(
                snap.data!,
                fit: BoxFit.contain,
                cacheWidth: 320,
                gaplessPlayback: true,
              );
            }
            return Center(
              child: snap.hasError
                  ? Text('Not available', style: sans(12, color: AppColors.fg3))
                  : const DelayedSpinner(size: 16, inline: true),
            );
          },
        ),
      );
}

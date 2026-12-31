import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'approval_answers.dart';
import 'desk/approval_card.dart';
import 'desk/desk_button.dart';
import 'desk/desk_toast.dart';
import 'mobile_kit/tokens.dart' show MK;
import 'mochi.dart';
import 'notification_banner.dart';
import 'notification_text.dart';
import 'platform.dart';
import 'session_quick_send.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Send { idle, sending, failed }

enum CardAction { none, approval, answer, reply, view }

CardAction cardActionFor(Map<String, dynamic> p) {
  final kind = '${p['kind'] ?? ''}'.split('.').last;
  final attention = p['attention'];
  final attentionType = attention is Map ? '${attention['type']}' : '';
  final dest = p['destination'];
  final destType = dest is Map ? '${dest['type']}' : '';
  final hasSession = '${p['session'] ?? ''}'.isNotEmpty ||
      (dest is Map && '${dest['id'] ?? ''}'.isNotEmpty && destType != 'task');
  if (kind == 'waiting') {
    if (!hasSession) return CardAction.none;
    if (attentionType == 'approval') return CardAction.approval;
    // A question is only answerable when the daemon supplied its payload. A
    // bare waiting event has no ask shape, so it can only open the session.
    if (attention is Map &&
        (attentionType == 'question' ||
            '${attention['text'] ?? ''}'.trim().isNotEmpty ||
            attention['choices'] is List)) {
      return CardAction.answer;
    }
    return CardAction.none;
  }
  if ((kind == 'term' || kind == 'message' || destType == 'conversation') &&
      hasSession) {
    return CardAction.reply;
  }
  if (const {'done', 'completed', 'error', 'failed'}.contains(kind)) {
    return CardAction.view;
  }
  return CardAction.none;
}

/// NT-02: a needs-you or message banner expanded in place. Desktop uses the
/// locked compact card: surface2 radius 14, a 36 reply field, and 28-high flat
/// buttons. Mobile keeps the roomier touch geometry.
class NotificationMessageCard extends StatefulWidget {
  const NotificationMessageCard({
    super.key,
    required this.payload,
    required this.onOpen,
    required this.onDismiss,
    required this.onHold,
    required this.onSent,
    this.send = quickSendForPayload,
    this.initiallyExpanded = true,
    this.embedded = false,
    this.lifted = false,
    this.focusNode,
    this.updates = 1,
    this.answered = false,
    this.onReview,
    this.onFailed,
  });

  final Map<String, dynamic> payload;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final ValueChanged<bool> onHold;
  final VoidCallback onSent;
  final Future<bool> Function(Map<String, dynamic>, QuickAction) send;
  final bool initiallyExpanded;
  final bool embedded;
  final bool lifted;

  /// The rest is for desktop toasts, which never take the keyboard themselves.
  final FocusNode? focusNode;

  /// How many messages of one session this toast stands for.
  final int updates;

  /// The request was answered in another place while the user was here.
  final bool answered;
  final VoidCallback? onReview;

  /// An answer did not arrive, so the toast has to stay.
  final VoidCallback? onFailed;

  @override
  State<NotificationMessageCard> createState() =>
      _NotificationMessageCardState();
}

class _NotificationMessageCardState extends State<NotificationMessageCard> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  var _state = _Send.idle;
  bool _replyExpanded = false;
  String _sending = 'Sending...';

  /// Which button started the send: it keeps its label and shows a spinner,
  /// so "Approve" never turns into "Approving...".
  String? _pressed;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => widget.onHold(_focus.hasFocus));
    _text.addListener(() => setState(() {}));
    if (!kMobile) {
      ApprovalAnswers.instance.addListener(_onAnswers);
      return;
    }
    widget.onHold(true);
    if (cardActionFor(widget.payload) != CardAction.approval) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(NotificationMessageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.answered && !oldWidget.answered) _keepFocus();
  }

  ApprovalAnswer? get _shared => ApprovalAnswers.instance.of(
      payloadSession(widget.payload),
      approvalRequestId(widget.payload['attention']));

  /// Answered from another place, by this app or not.
  bool get _answered =>
      widget.answered ||
      (_state != _Send.sending && (_shared?.sent ?? false));

  void _onAnswers() {
    if (!mounted) return;
    if (_answered) _keepFocus();
    setState(() {});
  }

  /// The buttons are going, so the keyboard steps back to the toast.
  void _keepFocus() {
    final node = widget.focusNode;
    if (node?.hasFocus ?? false) node!.requestFocus();
  }

  @override
  void dispose() {
    ApprovalAnswers.instance.removeListener(_onAnswers);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Without [done] the card just closes: the chat has the record.
  Future<void> _send(QuickAction action, String busyLabel, String? done,
      {String? pressed}) async {
    if (_state == _Send.sending) return;
    setState(() {
      _state = _Send.sending;
      _sending = busyLabel;
      _pressed = pressed;
    });
    widget.onHold(true);
    final ok = await widget.send(widget.payload, action);
    if (!mounted) return;
    if (ok) {
      HapticFeedback.lightImpact();
      if (done != null) toast(context, done);
      widget.onSent();
    } else {
      setState(() => _state = _Send.failed);
      if (!kMobile) {
        widget.onHold(_focus.hasFocus);
        widget.onFailed?.call();
      }
    }
  }

  void _submitText(CardAction action) {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _send(
        action == CardAction.answer
            ? QuickAnswer(answerText(widget.payload['attention'], t),
                via: 'notification')
            : QuickReply(t, via: 'notification'),
        'Sending...',
        'Sent');
  }

  Widget _phoneChip({
    required String label,
    required String icon,
    required VoidCallback? onTap,
    bool primary = false,
    bool busy = false,
    double? width,
  }) {
    final fill = primary ? AppColors.fg1 : AppColors.surface3;
    final fg = primary ? AppColors.bg : AppColors.fg1;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            width: width,
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (busy)
                  Spinner(size: 14, color: fg)
                else
                  AppIcon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14,
                          weight: FontWeight.w500, height: 1, color: fg)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _phoneReplyField(String hint) {
    final canSend = _state != _Send.sending && _text.text.trim().isNotEmpty;
    return SizedBox(
      height: 36,
      child: Row(children: [
        Expanded(
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              enabled: _state != _Send.sending,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitText(cardActionFor(widget.payload)),
              style: sans(14, color: AppColors.fg1),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: sans(14, color: AppColors.fg3),
              ),
            ),
          ),
        ),
        if (_text.text.trim().isNotEmpty) ...[
          const SizedBox(width: 6),
          SizedBox(
            width: 36,
            height: 36,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: 'Send',
              onPressed: canSend
                  ? () => _submitText(cardActionFor(widget.payload))
                  : null,
              icon: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: canSend ? AppColors.fg1 : AppColors.surface3,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AppIcon('arrow-up',
                      size: 13, color: canSend ? AppColors.bg : AppColors.fgDisabled),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  /// RC-18 phone cards are fixed-height notification messages, not the desktop
  /// expanded quick-action form. Reply composition is revealed only after the
  /// 36-high Reply chip is tapped, so the idle measurement stays exact.
  Widget _buildPhone(BuildContext context) {
    final p = widget.payload;
    final title = '${p['title'] ?? ''}'.trim();
    final name = title.isEmpty ? 'Snippet' : title;
    final attention = p['attention'];
    var body = notificationBody(p);
    if (body.isEmpty && attention is Map) {
      body = '${attention['label'] ?? attention['text'] ?? ''}'.trim();
    }
    final action = cardActionFor(p);
    final needs = notificationKind(p) == 'waiting';
    final busy = _state == _Send.sending;
    final failed = _state == _Send.failed;
    final choices = action == CardAction.answer
        ? answerChoices(attention)
        : const <(String, String)>[];
    final twoLineBody = action == CardAction.reply || action == CardAction.view;

    Widget statusOrActions() {
      // A button's own spinner shows a send it started; the status line is
      // only for a typed reply, which has no button of its own.
      if (busy && _pressed == null) {
        return Row(children: [
          Spinner(size: 14, color: AppColors.fg2),
          const SizedBox(width: 8),
          Text(_sending, style: sans(13, color: AppColors.fg2)),
        ]);
      }
      if (failed) {
        return Row(children: [
          AppIcon('x', size: 14, color: AppColors.fg1),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Could not send',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13, color: AppColors.fg1)),
          ),
          _phoneChip(
            label: 'Retry',
            icon: 'refresh',
            onTap: () => setState(() => _state = _Send.idle),
          ),
        ]);
      }
      return switch (action) {
        CardAction.none => const SizedBox.shrink(),
        CardAction.view => Align(
            alignment: Alignment.centerLeft,
            child:
                _phoneChip(label: 'View', icon: 'eye', onTap: widget.onOpen),
          ),
        CardAction.reply => Align(
            alignment: Alignment.centerLeft,
            child: _phoneChip(
              label: 'Reply',
              icon: 'reply',
              onTap: () {
                setState(() => _replyExpanded = true);
                _focus.requestFocus();
              },
            ),
          ),
        CardAction.approval => Row(children: [
            _phoneChip(
              label: 'Approve',
              icon: 'check',
              primary: true,
              busy: busy && _pressed == 'approve',
              onTap: busy
                  ? null
                  : () => _send(const QuickApprove(via: 'notification'),
                      'Approving...', 'Approved',
                      pressed: 'approve'),
            ),
            const SizedBox(width: 8),
            _phoneChip(
              label: 'Deny',
              icon: 'x',
              busy: busy && _pressed == 'deny',
              onTap: busy
                  ? null
                  : () => _send(const QuickDeny(via: 'notification'),
                      'Denying...', 'Denied',
                      pressed: 'deny'),
            ),
          ]),
        CardAction.answer => Row(children: [
            for (final (i, choice) in choices.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              _phoneChip(
                label: choice.$1,
                icon: 'check',
                busy: busy && _pressed == 'answer-$i',
                onTap: busy
                    ? null
                    : () => _send(
                        QuickAnswer(answerText(attention, choiceAnswer(choice)),
                            via: 'notification'),
                        'Sending answer...',
                        'Sent',
                        pressed: 'answer-$i'),
              ),
            ],
          ]),
      };
    }

    return Semantics(
      container: true,
      label: '$name, ${needs ? 'needs you' : 'message'}, $body',
      // A floating kit card: content-sized, a 32 face beside the name.
      child: Container(
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(MK.groupRadius),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 24,
                offset: const Offset(0, 8)),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            AgentMochi('${p['agent_id'] ?? 'snippet'}', size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(15, weight: W.label, color: AppColors.fg1)),
            ),
            const SizedBox(width: 8),
            Text(notificationAgo(p['created_at']),
                style: sans(13, color: AppColors.fg3, tabular: true)),
          ]),
          if (needs) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 18,
              child: Row(children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      color: AppColors.run, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Text('Needs you',
                    style: sans(13,
                        weight: FontWeight.w500, color: AppColors.fg2)),
              ]),
            ),
            const SizedBox(height: 4),
          ] else
            const SizedBox(height: 10),
          Text(body,
              maxLines: twoLineBody ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: sans(15, height: 21 / 15, color: AppColors.fg1)),
          if (action != CardAction.none || busy || failed) ...[
            const SizedBox(height: 12),
            SizedBox(height: 40, child: statusOrActions()),
          ],
          if (_replyExpanded && action == CardAction.reply && !busy) ...[
            const SizedBox(height: 8),
            _phoneReplyField('Reply to $name...'),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return kMobile ? _buildPhone(context) : _buildDesk(context);
  }

  void _decide(bool approve) => _send(
      approve
          ? const QuickApprove(via: 'notification')
          : const QuickDeny(via: 'notification'),
      approve ? 'Approving...' : 'Denying...',
      null,
      pressed: approve ? 'approve' : 'deny');

  /// A desktop toast: who, what state, and what it asks or says.
  Widget _buildDesk(BuildContext context) {
    final p = widget.payload;
    final title = '${p['title'] ?? ''}'.trim();
    final name = title.isEmpty ? 'Snippet' : title;
    final short = notificationShortName(name);
    final about = notificationContext(name);
    final attention = p['attention'];
    final label = attention is Map ? '${attention['label'] ?? ''}'.trim() : '';
    var body = notificationBody(p);
    if (body.isEmpty) body = label;
    final action = cardActionFor(p);
    final kind = notificationKind(p);
    final needs = kind == 'waiting';
    final failed = const {'error', 'failed'}.contains(kind);
    final busy = _state == _Send.sending;
    final brief =
        action == CardAction.approval ? approvalBrief(attention) : null;
    final choices = action == CardAction.answer
        ? answerChoices(attention)
        : const <(String, String)>[];
    final plain = sans(13, height: 18 / 13, color: AppColors.fg1);
    final quiet = plain.copyWith(color: AppColors.fg2);
    final state = _answered
        ? 'Already answered'
        : switch (action) {
            CardAction.approval => 'Needs your approval',
            CardAction.answer => 'Asked you a question',
            _ when needs => 'Waiting for you',
            _ when failed => 'Failed',
            _ when widget.updates > 1 => '${widget.updates} updates',
            _ => about,
          };

    Widget header(bool inside) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 22),
          child: Row(children: [
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Text(short,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: plain.copyWith(fontWeight: weightFor(W.label))),
                ),
                const SizedBox(width: 8),
                if (failed && !_answered) ...[
                  AppIcon('alert-triangle', size: 14, color: AppColors.danger),
                  const SizedBox(width: 5),
                ],
                // The state wins the room over a long name.
                Flexible(
                  flex: 3,
                  child: needs && !_answered
                      ? NeedsMark(state)
                      : Text(state,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: failed || _answered ? plain : quiet),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            if (inside)
              DeskToastClose(onTap: widget.onDismiss)
            else
              Text(notificationAgo(p['created_at']),
                  style: sans(12, height: 18 / 12, color: AppColors.fg3)),
          ]),
        );

    Widget text(String said, TextStyle style) => Text(said,
        maxLines: 3, overflow: TextOverflow.ellipsis, style: style);

    Widget foot(List<Widget> buttons) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 3),
          child: IgnoreHeldKeys(
            child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: buttons),
          ),
        );

    List<Widget> content() {
      if (action == CardAction.approval) {
        return [
          if (brief == null && body.isNotEmpty) text(body, plain),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 3),
            child: ApprovalShort(
              command: brief?.command ?? '',
              whole: brief?.whole ?? false,
              color: AppColors.fg1,
              gap: 12,
              footer: (canApprove) => ApprovalFooter(
                state: ApprovalSend.of(_shared,
                    busy: busy,
                    failed: _state == _Send.failed ? _pressed : null,
                    offline: ApprovalAnswers.instance.offline('${p['url']}')),
                onReview: canApprove ? null : widget.onReview ?? widget.onOpen,
                onDecide: _decide,
              ),
            ),
          ),
        ];
      }
      if (failed) {
        final said =
            [about, body].where((part) => part.isNotEmpty).join(': ');
        return [if (said.isNotEmpty) text(said, quiet)];
      }
      return [
        if (body.isNotEmpty) text(body, plain),
        if (_replyExpanded)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _deskField(busy: busy)),
        if (_state == _Send.failed)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Could not send. Try again.', style: quiet)),
        if (action == CardAction.answer && !_replyExpanded)
          foot([
            if (choices.isEmpty)
              DeskButton('Answer', primary: true, onTap: () {
                setState(() => _replyExpanded = true);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _focus.requestFocus();
                });
              }),
            for (final (i, c) in choices.indexed)
              DeskButton(c.$1,
                  leading: busy && _pressed == 'answer-$i'
                      ? Spinner(size: 13, color: AppColors.fg1)
                      : null,
                  onTap: busy
                      ? null
                      : () => _send(
                          QuickAnswer(answerText(attention, choiceAnswer(c)),
                              via: 'notification'),
                          'Sending...',
                          'Sent',
                          pressed: 'answer-$i')),
          ])
        else if (needs && action == CardAction.none)
          foot([DeskButton('Open', primary: true, onTap: widget.onOpen)]),
      ];
    }

    return DeskToast(
      focusNode: widget.focusNode,
      label: [short, state, body].where((x) => x.isNotEmpty).join(', '),
      onOpen: widget.onOpen,
      onClose: widget.onDismiss,
      builder: (context, inside) =>
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AgentMochi('${p['agent_id'] ?? 'snippet'}', size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header(inside),
                if (!_answered)
                  ...content()
                // Keeps its height, so nothing slides under the pointer.
                else if (inside)
                  Visibility(
                      visible: false,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: content())),
                if (busy)
                  Semantics(
                      liveRegion: true,
                      label: _sending,
                      child: const SizedBox.shrink()),
              ]),
        ),
      ]),
    );
  }

  Widget _deskField({required bool busy}) {
    final action = cardActionFor(widget.payload);
    final canSend = !busy && _text.text.trim().isNotEmpty;
    return Container(
      key: const ValueKey('reply-field'),
      height: 32,
      padding: const EdgeInsets.only(left: 10, right: 3),
      decoration: BoxDecoration(
          color: AppColors.surface1, borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _text,
            focusNode: _focus,
            enabled: !busy,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submitText(action),
            style: sans(12.5, color: AppColors.fg1),
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Answer...',
              hintStyle: sans(12.5, color: AppColors.fg3),
            ),
          ),
        ),
        if (_text.text.trim().isNotEmpty)
          IconButton(
            tooltip: 'Send',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 26, height: 26),
            onPressed: canSend ? () => _submitText(action) : null,
            icon: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                  color: canSend ? AppColors.fg1 : AppColors.surface3,
                  borderRadius: BorderRadius.circular(6)),
              child: Center(
                  child: AppIcon('arrow-up',
                      size: 12, color: canSend ? AppColors.bg : AppColors.fgDisabled)),
            ),
          ),
      ]),
    );
  }
}

/// Terminal-state colour is deliberately neutral in chat chrome; the words and
/// icons carry failed/done state.
Color notificationTone(Map<String, dynamic> p) =>
    switch ('${p['kind'] ?? ''}'.split('.').last) {
      'waiting' => AppColors.fg2,
      'done' || 'completed' => AppColors.fg2,
      'error' || 'failed' => AppColors.fg2,
      'idle' => AppColors.fg3,
      _ => AppColors.fg3,
    };

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/ask_kit.dart';
import '../chat/brief_disclosure.dart';
import '../envelope.dart' show envelopeChild;
import '../api.dart' show DaemonClient;
import '../media_views.dart' show SentAttachmentMedia, parseSentAttachments;
import '../platform.dart';
import '../transcript_card.dart';
import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart';
import '../chat/chat_card.dart';
import '../chat/chat_style.dart'
    show chatMarkdownStyle, chatMarkdownExtensions, runRadius;
import '../chat/draft_sink.dart';
import '../chat/fold_card.dart';
import '../chat/signal_row.dart';
import '../chat/system_notice.dart';
import '../mochi.dart';
import '../tap_detector.dart';
import '../clock.dart';
import 'lead/lead_state.dart'
    show
        QuietWakeRun,
        GroupMessage,
        AmbientTurn,
        AssignmentEnvelope,
        AutonomousRound,
        BoardMessage,
        DirectMessage,
        MissionEnvelope,
        WorkerQuestion,
        WatchEnvelope,
        parseTaskOffer;
import '../app_activity.dart';

export '../chat/brief_disclosure.dart' show CardMarkdownBody;

/// A relayed message, brief or report as one line that opens here.
class _RelayCard extends StatelessWidget {
  const _RelayCard({
    this.icon,
    this.agentId,
    this.name = '',
    this.kind = '',
    this.status = '',
    this.alarm = false,
    this.showReason = false,
    this.replyExpected = false,
    this.title = '',
    required this.body,
    this.brief = false,
    this.footer = '',
    this.pinned = false,
    this.client,
  });

  final String? icon;

  /// When the sender is an agent, its face leads the line.
  final String? agentId;
  final String name;
  final String kind;
  final String status;
  final bool alarm;

  /// The first words follow the title, so a blocked report says why.
  final bool showReason;
  final bool replyExpected;
  final String title;
  final String body;
  final bool brief;
  final String footer;
  final bool pinned;
  final DaemonClient? client;

  @override
  Widget build(BuildContext context) {
    final media = _relayedMedia(client, body, mine: false);
    final text = _relayedText(body, media).trim();
    final head = title.trim();
    final foot = footer.trim();
    final extra = media != null || foot.isNotEmpty;
    return FoldCard(
      icon: icon,
      agentId: agentId,
      name: name,
      kind: kind,
      status: status,
      alarm: alarm,
      replyExpected: replyExpected,
      title: head,
      text: head.isEmpty || showReason ? firstWords(text) : '',
      files: media == null ? 0 : parseSentAttachments(body).length,
      pinned: pinned,
      more: extra ||
          (head.isEmpty ? moreThanFirstWords(text) : text.isNotEmpty),
      onCopy: text.isEmpty ? null : () => _copyCard(context, text),
      body: !extra && text.isEmpty
          ? null
          : (context) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (media != null) media,
                  if (media != null && text.isNotEmpty)
                    const SizedBox(height: 8),
                  if (text.isNotEmpty)
                    brief
                        ? BriefBody(body: text, style: FoldCard.bodyStyle)
                        : CardMarkdownBody(
                            body: text,
                            blockSpacing: 8,
                            style: FoldCard.bodyStyle),
                  if (foot.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(foot,
                        style: FoldCard.bodyStyle
                            .copyWith(color: AppColors.fg3)),
                  ],
                ],
              ),
    );
  }
}

Future<void> _copyCard(BuildContext context, String text) async {
  HapticFeedback.mediumImpact();
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) toast(context, 'Copied');
  } catch (_) {
    if (context.mounted) toast(context, 'Could not copy', danger: true);
  }
}

/// A relayed message's attachments, read from its body markers, in the chat
/// treatment; null without a client or attachments.
Widget? _relayedMedia(DaemonClient? client, String body, {required bool mine}) {
  if (client == null || !SentAttachmentMedia.hasAttachments(body)) return null;
  return SentAttachmentMedia(
    client: client,
    text: body,
    crossAxisAlignment:
        mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
  );
}

/// [body] without the marker lines once [media] shows them.
String _relayedText(String body, Widget? media) =>
    media == null ? body : hideAttachmentMarkers(body);

/// Something the user wrote, relayed into a session: their usual bubble.
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.body, this.client});

  final String body;
  final DaemonClient? client;

  @override
  Widget build(BuildContext context) {
    final media = _relayedMedia(client, body, mine: true);
    final text = _relayedText(body, media).trim();
    final bubble = Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
      decoration: BoxDecoration(
        color: AppColors.surface3,
        borderRadius: runRadius(
            mine: true, first: true, last: true, round: kMobile ? 16 : 18),
      ),
      // Plain chat markdown, sized to the words like every other bubble.
      child: MarkdownBody(
        data: unwrapCodedLinks(text),
        selectable: true,
        styleSheet: chatMarkdownStyle(context, mine: true),
        extensionSet: chatMarkdownExtensions,
        onTapLink: (txt, href, _) => openMarkdownLink(href, context, txt),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, box) => Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxWidth: kMobile ? box.maxWidth * 0.86 : 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Attachments sit above the words, outside the bubble.
                if (media != null) media,
                if (media != null && text.isNotEmpty)
                  const SizedBox(height: 6),
                if (media == null || text.isNotEmpty) bubble,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The agent id behind a sender label, or null for sessions, you and unknowns.
String? _agentOf(String raw) {
  var t = raw.trim();
  if (t.startsWith('agent:')) t = t.substring(6);
  if (t.isEmpty || t == 'you' || t == 'local' || t == 'human') return null;
  if (t.contains(':') || t.contains('/')) return null;
  return t;
}

/// Names a sender without raw ids: `session:snippet-mobile-8f8d29/conversations/x`
/// reads "the snippet-mobile session"; `agent:x` reads the agent's name.
String _who(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return 'someone';
  if (t == 'you') return t;
  if (t.startsWith('session:')) {
    var id = t.substring(8);
    final slash = id.indexOf('/');
    if (slash >= 0) id = id.substring(0, slash);
    id = id.replaceFirst(RegExp(r'-[0-9a-f]{8,}$'), '');
    return id.isEmpty ? 'a session' : 'the $id session';
  }
  return agentDisplayName(t);
}

/// "Lead, Snippet and Reviewer".
String _names(List<String> ids) {
  final n = [for (final i in ids) agentDisplayName(i)];
  if (n.length < 2) return n.join();
  return '${n.sublist(0, n.length - 1).join(', ')} and ${n.last}';
}

class MissionEnvelopeCard extends StatelessWidget {
  const MissionEnvelopeCard({super.key, required this.envelope});
  final MissionEnvelope envelope;

  @override
  Widget build(BuildContext context) {
    final (icon, tag) = switch (envelope.eventKind) {
      'working' => ('activity', 'Working'),
      'done' => ('check', 'Done'),
      'blocked' => ('alert-triangle', 'Blocked'),
      'failed' => ('x-circle', 'Failed'),
      'stalled' => ('alert-triangle', 'Stalled'),
      'cancelled' => ('x-circle', 'Cancelled'),
      'message' => ('message', 'Message'),
      'update' => ('info', 'Update'),
      _ => ('inbox', 'New task'),
    };
    final title = envelope.title.trim();
    if (envelope.review.isNotEmpty) {
      final findings = envelope.review == 'findings';
      return _RelayCard(
        icon: findings ? 'alert-triangle' : 'eye',
        kind: envelope.round.isEmpty
            ? 'Review'
            : 'Review, round ${envelope.round}',
        status: findings ? 'Changes asked' : 'To review',
        alarm: findings,
        title: title.isEmpty ? 'Task' : title,
        body: envelope.summary,
      );
    }
    final alarm =
        envelope.eventKind == 'blocked' || envelope.eventKind == 'failed';
    final isNew = tag == 'New task';
    return _RelayCard(
      icon: alarm ? 'alert-triangle' : icon,
      kind: envelope.isRecurring
          ? 'Wake run'
          : envelope.isReport
              ? 'Task report'
              : isNew
                  ? tag
                  : 'Lead',
      status: isNew && !envelope.isRecurring && !envelope.isReport ? '' : tag,
      alarm: alarm,
      showReason: alarm,
      title: title.isEmpty ? (envelope.isRecurring ? 'Wake run' : 'Task') : title,
      body: envelope.summary,
      brief: !envelope.isReport,
    );
  }
}

enum PlanStep { done, now, todo }

List<(String, PlanStep)> parsePlanSteps(String summary) => [
      for (final raw in summary.split('\n'))
        if (raw.trim().startsWith('- '))
          switch (raw.trim().substring(2).trim()) {
            final t
                when t.startsWith('~~') && t.endsWith('~~') && t.length > 4 =>
              (t.substring(2, t.length - 2), PlanStep.done),
            final t when t.startsWith('**') && t.endsWith('** · now') => (
                t.substring(2, t.length - '** · now'.length),
                PlanStep.now
              ),
            final t => (t, PlanStep.todo),
          },
    ];

class PlanChecklist extends StatefulWidget {
  const PlanChecklist({super.key, required this.steps});
  final List<(String, PlanStep)> steps;

  @override
  State<PlanChecklist> createState() => _PlanChecklistState();
}

class _PlanChecklistState extends State<PlanChecklist> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    const cap = 4;
    var shown = steps;
    if (!_open && steps.length > cap) {
      final now = steps.indexWhere((s) => s.$2 != PlanStep.done);
      final from =
          (now < 0 ? steps.length - cap : now - 1).clamp(0, steps.length - cap);
      shown = steps.sublist(from, from + cap);
    }
    final style = TranscriptCard.bodyStyle;
    final lineH = style.fontSize! * style.height!;
    Widget mark(PlanStep s) => SizedBox(
          width: 14,
          height: lineH,
          child: Center(
            child: switch (s) {
              PlanStep.done => AppIcon('check', size: 11, color: AppColors.fg3),
              PlanStep.now => Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      color: AppColors.accent, shape: BoxShape.circle)),
              PlanStep.todo => Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.fg3, width: 1))),
            },
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizeEase(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (text, state) in shown)
                Padding(
                  padding: EdgeInsets.only(bottom: S.of(3)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      mark(state),
                      SizedBox(width: S.s6),
                      Expanded(
                        child: Text(text,
                            maxLines: _open ? null : 1,
                            overflow: _open ? null : TextOverflow.ellipsis,
                            style: style.copyWith(
                                color: switch (state) {
                              PlanStep.done => AppColors.fg3,
                              PlanStep.now => AppColors.fg1,
                              PlanStep.todo => AppColors.fg2,
                            })),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (steps.length > cap)
          Padding(
            padding: EdgeInsets.only(top: S.s4, left: S.s20),
            child: QuietPillButton(
              icon: _open ? 'chevron-up' : 'chevron-down',
              label: _open ? 'Show less' : 'Show all ${steps.length} steps',
              onTap: () => setState(() => _open = !_open),
            ),
          ),
      ],
    );
  }
}

class BoardMessageCard extends StatelessWidget {
  const BoardMessageCard({super.key, required this.message});
  final BoardMessage message;

  @override
  Widget build(BuildContext context) {
    final from =
        message.fromId.trim().isEmpty ? 'Someone' : _who(message.fromId);
    return _RelayCard(
      icon: 'coordination',
      agentId: _agentOf(message.fromId),
      name: from,
      kind: 'Board',
      body: message.body,
      pinned: from == 'you',
    );
  }
}

class DirectMessageCard extends StatelessWidget {
  const DirectMessageCard({super.key, required this.message, this.client});
  final DaemonClient? client;
  final DirectMessage message;

  @override
  Widget build(BuildContext context) {
    final who = _who(message.fromLabel);
    final offer = message.isReply ? null : parseTaskOffer(message.body);
    if (offer != null) {
      return _RelayCard(
        icon: 'inbox',
        agentId: _agentOf(message.fromId),
        kind: who == 'you' ? 'Task offer' : 'Task offer from $who',
        title: offer.title,
        body: offer.briefing,
        brief: true,
        footer: 'Starts once claimed; the agent can also ask or decline',
      );
    }
    // What the user wrote stays a bubble and never closes.
    if (who == 'you') {
      return _MessageBubble(body: message.body, client: client);
    }
    final notice = parseSystemNotice(message.body);
    final typed = message.messageKind.replaceAll('_', ' ').trim();
    final handoff =
        notice?.kind == 'handoff' || message.messageKind == 'handoff_note';
    return _RelayCard(
      icon: notice?.icon ?? (message.isReply ? 'corner-down-right' : 'message'),
      agentId: _agentOf(message.fromId),
      name: who,
      kind: handoff
          ? 'Handoff'
          : message.isReply
              ? 'Reply'
              : typed.isEmpty
                  ? 'Message'
                  : '${typed[0].toUpperCase()}${typed.substring(1)}',
      status: message.urgent ? 'Urgent' : '',
      alarm: message.urgent,
      title: notice?.summary ?? '',
      body: notice?.handoffBriefs.firstOrNull ?? notice?.detail ?? message.body,
      brief: handoff,
      client: client,
    );
  }
}

class GroupMessageCard extends StatelessWidget {
  const GroupMessageCard({super.key, required this.message, this.client});
  final GroupMessage message;
  final DaemonClient? client;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final group = m.title.isEmpty ? 'a group' : m.title;
    if (m.added) {
      return _RelayCard(
        icon: 'users',
        name: 'Added to $group',
        body: [
          if (m.members.isNotEmpty) _names(m.members),
          if (m.lead.isNotEmpty) '${agentDisplayName(m.lead)} runs it',
        ].join('. '),
      );
    }
    final who = _who(m.fromLabel);
    return _RelayCard(
      icon: 'users',
      agentId: _agentOf(m.fromId),
      name: who == 'you' ? 'You' : who,
      kind: 'in $group',
      replyExpected: m.replyExpected,
      body: m.body,
      pinned: who == 'you',
      client: client,
    );
  }
}

class AutonomousRoundCard extends StatefulWidget {
  const AutonomousRoundCard({super.key, required this.round});
  final AutonomousRound round;

  @override
  State<AutonomousRoundCard> createState() => _AutonomousRoundCardState();
}

class _AutonomousRoundCardState extends State<AutonomousRoundCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.round;
    final sections = [
      ('Due', r.due),
      ('Changed', r.changed),
      ('Open', r.open),
      ('Next wakes', r.scheduled),
    ].where((s) => s.$2.isNotEmpty).toList();
    final items = [for (final s in sections) ...s.$2.map(_plain)];
    final summary = r.firstRound
        ? 'Automated wakes switched on'
        : r.due.isNotEmpty
            ? '${r.due.length} due'
            : r.changed.isNotEmpty
                ? '${r.changed.length} changed'
                : 'nothing new';
    final body = TranscriptCard.bodyStyle;
    final shown = r.due.isNotEmpty
        ? r.due.first
        : r.changed.isNotEmpty
            ? r.changed.first
            : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SignalRow(
          icon: 'clock',
          tone: r.due.isNotEmpty ? SignalTone.run : SignalTone.neutral,
          text: 'Woke on schedule \u00b7 $summary',
          sub: shown.isEmpty ? null : _plain(shown),
          time: _roundTime(r.time),
          onTap: items.isEmpty ? null : () => setState(() => _open = !_open),
        ),
        Reveal(
          show: _open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, list) in sections) ...[
                Padding(
                  padding: EdgeInsets.only(left: S.of(28), top: S.s4),
                  child: Text(label,
                      style: sans(TranscriptCard.metaSize,
                          weight: W.label, color: AppColors.fg3)),
                ),
                for (final item in list)
                  Padding(
                    padding: EdgeInsets.only(left: S.of(28), top: S.s2),
                    child: CardMarkdownBody(body: item, style: body),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One quiet row for a run of automated wakes that needed nothing from the user.
class QuietWakesRow extends StatefulWidget {
  const QuietWakesRow({super.key, required this.run});
  final QuietWakeRun run;

  @override
  State<QuietWakesRow> createState() => _QuietWakesRowState();
}

class _QuietWakesRowState extends State<QuietWakesRow> {
  bool _open = false;

  // The day is dropped when the run stays within one day.
  String get _span {
    final wakes = widget.run.wakes;
    final first = _roundTime(wakes.first.time);
    final firstTime = first.split(' ').last;
    if (wakes.length == 1) return firstTime;
    final last = _roundTime(wakes.last.time);
    final lastTime = last.split(' ').last;
    final sameDay = first.split(' ').first == last.split(' ').first;
    return sameDay ? '$firstTime to $lastTime' : '$first to $last';
  }

  @override
  Widget build(BuildContext context) {
    final wakes = widget.run.wakes;
    final meta = TranscriptCard.metaSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardRowPress(
          expanded: _open,
          onTap: () => setState(() => _open = !_open),
          child: Container(
            constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(children: [
              Text('${wakes.length} quiet wake${wakes.length == 1 ? '' : 's'}',
                  style: sans(meta, weight: W.label, color: AppColors.fg2)),
              const SizedBox(width: 8),
              Expanded(
                child: Text('nothing new, nothing to action',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(meta, color: AppColors.fg3)),
              ),
              const SizedBox(width: 8),
              Text(_span, style: sans(meta - 1, color: AppColors.fg3)),
              const SizedBox(width: 8),
              DisclosureChevron(
                  open: _open, down: true, size: 14, color: AppColors.fg3),
            ]),
          ),
        ),
        Reveal(
          show: _open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final wake in wakes)
                Padding(
                  padding:
                      EdgeInsets.only(left: S.of(28), top: S.s4, bottom: S.s4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_roundTime(wake.time),
                          style: sans(meta, color: AppColors.fg3)),
                      SizedBox(height: S.s2),
                      CardMarkdownBody(body: wake.reply),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

String _roundTime(String time) {
  final parts = time.trim().split(RegExp(r'\s+'));
  if (parts.length < 2) return time.isEmpty ? 'Wake' : time;
  return '${parts.first} ${parts.last}';
}

String _plain(String line) => line.replaceAll('**', '');

class WorkerQuestionCard extends StatelessWidget {
  const WorkerQuestionCard({super.key, required this.question});
  final WorkerQuestion question;

  @override
  Widget build(BuildContext context) {
    if (!kMobile) {
      return DesktopAskCard(
        kindLabel: 'Lane question',
        title: question.question.trim(),
        meta: question.task.trim(),
        payload: Text('Lead answers from your brief, or pings you',
            style: sans(12, height: 17 / 12, color: AppColors.fg2)),
        actions: [
          AskButton('Answer for Lead',
              variant: AskButtonVariant.primary,
              onTap: () => DraftSink.use('Answer for Lead: ')),
          AskButton('Forward to me', variant: AskButtonVariant.secondary,
              onTap: () {
            Clipboard.setData(ClipboardData(text: question.question.trim()));
            toast(context, 'Question copied');
          }),
        ],
      );
    }
    return ChatCard(children: [
      ChatCardHeader(
        title: question.question.trim(),
        subtitle: question.task.trim(),
        trailing: const ChatCardPill('1 of 1'),
      ),
      ChatCardBody(
        child: Text(
          'Lead answers from your brief, or pings you',
          style: sans(TranscriptCard.metaSize, color: AppColors.fg3),
        ),
      ),
      if (kMobile)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Builder(
            builder: (context) => Row(children: [
              Expanded(
                child: _workerBtn('Answer for Lead', true, () {
                  // Opens the composer with the answer started for Lead.
                  DraftSink.use('Answer for Lead: ');
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _workerBtn('Forward to me', false, () {
                  Clipboard.setData(
                      ClipboardData(text: question.question.trim()));
                  toast(context, 'Question copied');
                }),
              ),
            ]),
          ),
        ),
    ]);
  }

  Widget _workerBtn(String label, bool outlined, VoidCallback onTap) =>
      Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: outlined ? AppColors.surface2 : AppColors.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: AppColors.border),
          ),
          child: InkWell(
            customBorder:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                child: Text(label,
                    textAlign: TextAlign.center,
                    style: sans(14,
                        weight: W.label,
                        color: outlined ? AppColors.fg1 : AppColors.fg2)),
              ),
            ),
          ),
        ),
      );
}

class AgentMessageCard extends StatelessWidget {
  const AgentMessageCard({
    super.key,
    required this.agentId,
    required this.body,
    required this.outbound,
    this.laneTitle,
    this.meId,
    this.meName,
    this.time,
    this.at,
    this.client,
  });

  final DaemonClient? client;
  final String agentId;
  final String body;
  final bool outbound;
  final String? laneTitle;

  /// This session's own agent, for the "Me to Them" label.
  final String? meId;
  final String? meName;
  final String? time;

  /// Raw event time, for lane cards.
  final dynamic at;

  @override
  Widget build(BuildContext context) {
    final lane = agentId.startsWith('lane ');
    if (lane) {
      final given = laneTitle?.trim() ?? '';
      // The daemon names a lane's messages `lane «title»`.
      final raw = agentId.substring(5).trim();
      final bare = raw.startsWith('«') && raw.endsWith('»') && raw.length > 1
          ? raw.substring(1, raw.length - 1).trim()
          : raw;
      final laneName = given.isNotEmpty ? given : bare;
      return LaneMessageCard(
        laneTitle: laneName,
        notes: outbound ? const [] : [LaneNote(body: body, at: at)],
        reply: outbound ? body : null,
        replyAt: outbound ? at : null,
        meId: meId,
        meName: meName,
      );
    }
    return AgentNamesBuilder(builder: (context, names) {
      final them = agentDisplayName(agentId, names);
      final meKey = meId?.trim() ?? '';
      final me = (meName?.trim().isNotEmpty ?? false)
          ? meName!.trim()
          : (meKey.isEmpty ? '' : agentDisplayName(meKey, names));
      final env = parseCoordinationEnvelope(body);
      if (env != null) {
        final sender = outbound ? (me.isEmpty ? 'You' : me) : them;
        final sig = envelopeSignal(env, sender);
        final authoredHandoff = env.tag == 'handoff'
            ? envelopeChild(env.text, 'handoff_brief') ?? ''
            : '';
        final brief = switch (env.tag) {
          'lead_task' || 'task_dispatched' || 'coordination_assignment' =>
            env.field('scope'),
          'task_offer' => parseTaskOffer(body)?.briefing ?? '',
          'handoff' => authoredHandoff.trim().isNotEmpty
              ? authoredHandoff
              : env.field('handoff_note').isNotEmpty
                  ? env.field('handoff_note')
                  : env.field('note'),
          _ => '',
        };
        final showBrief = isLongBrief(brief);
        final row = SignalRow(
          icon: sig.icon,
          tone: sig.tone,
          leading: outbound && meKey.isEmpty
              ? null
              : AgentMochi(outbound ? meKey : agentId, size: 20),
          text: sig.text,
          sub: showBrief
              ? null
              : authoredHandoff.trim().isNotEmpty
                  ? authoredHandoff
                  : sig.sub,
          time: time,
        );
        if (!showBrief) return row;
        final speaker = outbound ? meKey : agentId;
        return _RelayCard(
          icon: 'inbox',
          agentId: speaker.isEmpty ? null : speaker,
          kind: switch (env.tag) {
            'task_offer' => 'Task offer',
            'handoff' => 'Handoff',
            'coordination_assignment' => 'Assignment',
            _ => 'New task',
          },
          title: signalPlain(sig.text),
          body: brief,
          brief: true,
        );
      }
      final speaker = outbound ? meKey : agentId;
      return _RelayCard(
        icon: outbound ? 'send' : 'message',
        agentId: speaker.isEmpty ? null : speaker,
        name: outbound ? (me.isEmpty ? 'To $them' : '$me to $them') : them,
        kind: 'Message',
        body: body,
        client: client,
      );
    });
  }
}

/// One message in a lane card: its body and when it arrived.
class LaneNote {
  const LaneNote({required this.body, this.at});
  final String body;
  final dynamic at;
}

/// The glyph a lane wears in chat, read from its title.
String laneGlyph(String title) {
  final t = title.toLowerCase();
  if (RegExp(r'setting|config|prefer').hasMatch(t)) return 'settings';
  if (RegExp(r'tool|terminal|shell|cli').hasMatch(t)) return 'terminal';
  if (RegExp(r'agent|bot').hasMatch(t)) return 'bot';
  if (RegExp(r'test|check|verif').hasMatch(t)) return 'check-check';
  if (RegExp(r'search|research|audit').hasMatch(t)) return 'search';
  if (RegExp(r'git|branch|pr\b|merge').hasMatch(t)) return 'git-branch';
  return 'layers';
}

DateTime? _eventDate(dynamic raw) {
  if (raw is num && raw > 0) {
    final ms = raw > 100000000000 ? raw.toInt() : (raw * 1000).toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
  if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw)?.toLocal();
  return null;
}

String _elapsed(Duration d) {
  if (d.inMinutes < 1) return '';
  if (d.inMinutes < 60) return ' ${d.inMinutes} min';
  return ' ${d.inHours} h';
}

/// The status word in a lane card's header.
String laneStatusWord({required List<LaneNote> notes, bool answered = false}) {
  if (notes.isEmpty) return '';
  if (notes.last.body.contains('?')) return answered ? 'asked' : 'asks';
  return notes.length > 1 ? '${notes.length} notes' : 'note';
}

/// A lane's notes to its parent, grouped, with the parent's reply inside.
/// [notes] runs oldest first; empty means the parent told the lane first.
class LaneMessageCard extends StatefulWidget {
  const LaneMessageCard({
    super.key,
    required this.laneTitle,
    required this.notes,
    this.reply,
    this.replyAt,
    this.meId,
    this.meName,
    this.waiting = false,
    this.onOpenLane,
  });

  final String laneTitle;
  final List<LaneNote> notes;
  final String? reply;
  final dynamic replyAt;
  final String? meId;
  final String? meName;

  /// The newest note asks, nobody answered, and the lane still runs.
  final bool waiting;
  final VoidCallback? onOpenLane;

  @override
  State<LaneMessageCard> createState() => _LaneMessageCardState();
}

class _LaneMessageCardState extends State<LaneMessageCard> {
  bool _open = false;
  bool _earlier = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _syncTick();
  }

  @override
  void didUpdateWidget(covariant LaneMessageCard old) {
    super.didUpdateWidget(old);
    _syncTick();
  }

  // The waiting clock reads in minutes; refresh it once a minute.
  void _syncTick() {
    if (widget.waiting && _tick == null) {
      _tick = ActivityPoll(
          const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
    } else if (!widget.waiting) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  // Markup only: underscores stay, they are part of file and symbol names.
  static String _plain(String body) => body
      .replaceAll(RegExp(r'^\s*(#+|>)\s*', multiLine: true), '')
      .replaceAll(RegExp(r'\*\*|`'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Nobody is waiting on this lane, so it closes like any other message.
  Widget _closing() {
    final notes = widget.notes;
    final reply = widget.reply?.trim() ?? '';
    final latest = notes.isEmpty ? reply : notes.last.body.trim();
    final word =
        laneStatusWord(notes: notes, answered: reply.isNotEmpty);
    final quiet = sans(13.5, height: 20 / 13.5, color: AppColors.fg3);
    Widget words(String text) => CardMarkdownBody(
        body: text, blockSpacing: 8, style: FoldCard.bodyStyle);
    return FoldCard(
      id: Object.hash('lane', widget.laneTitle, notes.firstOrNull?.at, reply),
      icon: laneGlyph(widget.laneTitle),
      name: widget.laneTitle,
      kind: notes.isEmpty
          ? 'Told'
          : '${notes.length} ${notes.length == 1 ? 'note' : 'notes'}'
              '${word.startsWith('ask') ? ', asked' : ''}',
      text: firstWords(latest),
      more: notes.length > 1 ||
          (notes.isNotEmpty && reply.isNotEmpty) ||
          moreThanFirstWords(latest),
      body: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, n) in notes.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            if (notes.length > 1)
              if (formatEventTime(n.at) case final time?)
                Text(time, style: quiet),
            words(n.body.trim()),
          ],
          if (reply.isNotEmpty) ...[
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              AgentNamesBuilder(builder: (_, names) {
                final given = widget.meName?.trim() ?? '';
                final me = widget.meId?.trim() ?? '';
                return Text(
                    given.isNotEmpty
                        ? given
                        : (me.isEmpty ? 'You' : agentDisplayName(me, names)),
                    style: quiet.copyWith(
                        fontWeight: weightFor(FontWeight.w500),
                        color: AppColors.fg1));
              }),
            ],
            words(reply),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.waiting) return _closing();
    final notes = widget.notes;
    final newest = notes.last;
    final earlier = notes.sublist(0, notes.length - 1);
    // Flush with the transcript text: no tile, so nothing to indent past.
    const indent = 0.0;
    final faint = AppColors.fg3;

    var status = laneStatusWord(notes: notes);
    if (status == 'asks') {
      final at = _eventDate(newest.at);
      status =
          'asks · waiting${at == null ? '' : _elapsed(DateTime.now().difference(at))}';
    }

    final text = sans(kMobile ? 13 : 12.5,
        height: kMobile ? 20 / 13 : 18 / 12.5,
        color: kMobile ? AppColors.fg3 : AppColors.fg2);
    Widget noteBody(LaneNote n, {required bool open}) => open
        ? CardMarkdownBody(body: n.body.trim())
        : Text(_plain(n.body),
            maxLines: 3, overflow: TextOverflow.ellipsis, style: text);

    if (!kMobile) {
      final statusBg = AppColors.run.withValues(alpha: 0.12);
      final statusFg = AppColors.run;
      final bodyChildren = <Widget>[];
      if (earlier.isNotEmpty) {
        bodyChildren.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _earlier = !_earlier),
            child: Row(children: [
              DisclosureChevron(
                  open: _earlier, size: 12, color: AppColors.fg3),
              const SizedBox(width: 5),
              Text(
                  _earlier
                      ? 'Hide ${earlier.length} earlier'
                      : '${earlier.length} earlier',
                  style: sans(11.5,
                      height: 16 / 11.5,
                      weight: FontWeight.w500,
                      color: AppColors.fg3)),
            ]),
          ),
        ));
        bodyChildren.add(Reveal(
          show: _earlier,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final n in earlier)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: noteBody(n, open: _open)),
                        if (formatEventTime(n.at) case final t?) ...[
                          const SizedBox(width: 8),
                          Text(t,
                              style: sans(11.5,
                                  height: 18 / 11.5, color: faint)),
                        ],
                      ]),
                ),
            ],
          ),
        ));
      }
      bodyChildren.add(noteBody(newest, open: _open));

      return Container(
        width: double.infinity,
        margin: EdgeInsets.symmetric(vertical: S.s4),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(kCardRadius),
          border: Border.all(
            color: AppColors.run.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _open = !_open),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: AppColors.border)),
                ),
                child: Row(children: [
                  Expanded(
                    child: Row(children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                            color: AppColors.run, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(widget.laneTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(12.5,
                                height: 16 / 12.5,
                                weight: FontWeight.w500,
                                color: AppColors.fg1)),
                      ),
                      if (status.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(status,
                              style: sans(11,
                                  height: 15 / 11,
                                  weight: FontWeight.w500,
                                  color: statusFg)),
                        ),
                      ],
                    ]),
                  ),
                  const SizedBox(width: 8),
                  DisclosureChevron(
                      open: _open, size: 12, color: AppColors.fg3),
                ]),
              ),
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                  child: SizeEase(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: bodyChildren,
                    ),
                  ),
                ),
              if (widget.onOpenLane != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      AskButton('Open lane',
                          variant: AskButtonVariant.secondary,
                          onTap: widget.onOpenLane!),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final header = Row(children: [
      Expanded(
        child: Row(children: [
          Flexible(
            child: Text(widget.laneTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13,
                    weight: FontWeight.w500,
                    height: 18 / 13,
                    color: AppColors.fg2)),
          ),
          if (status.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(status,
                style: sans(12,
                    height: 18 / 12.5,
                    color: AppColors.run)),
          ],
        ]),
      ),
    ]);

    final children = <Widget>[header];
    if (earlier.isNotEmpty) {
      children.add(Padding(
        padding: EdgeInsets.only(left: indent),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _earlier = !_earlier),
          child: Row(children: [
            Container(
                width: 4,
                height: 4,
                decoration:
                    BoxDecoration(color: faint, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(
                _earlier
                    ? 'Hide ${earlier.length} earlier'
                    : '${earlier.length} earlier',
                style: sans(12, height: 18 / 12, color: AppColors.fg3)),
          ]),
        ),
      ));
      children.add(Reveal(
        show: _earlier,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < earlier.length; i++) ...[
              if (i > 0) const SizedBox(height: 2),
              Padding(
                padding: EdgeInsets.only(left: indent),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: noteBody(earlier[i], open: _open)),
                      if (formatEventTime(earlier[i].at) case final t?) ...[
                        const SizedBox(width: 8),
                        Text(t,
                            style:
                                sans(12, height: 20 / 12, color: faint)),
                      ],
                    ]),
              ),
            ],
          ],
        ),
      ));
    }
    children.add(Padding(
      padding: EdgeInsets.only(left: indent),
      child: noteBody(newest, open: _open),
    ));
    if (widget.onOpenLane != null) {
      children.add(Padding(
        padding: EdgeInsets.only(left: indent, top: 6),
        child: Row(children: [
          _LaneCardButton(label: 'Open lane', onTap: widget.onOpenLane!),
        ]),
      ));
    }

    return TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _open = !_open),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: SizeEase(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LaneCardButton extends StatelessWidget {
  const _LaneCardButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(R.of(10));
    return Material(
      color: AppColors.surface3,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: Desk.buttonEdge),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(label, style: sans(13, color: AppColors.fg1)),
        ),
      ),
    );
  }
}

class ParentMessageCard extends StatelessWidget {
  const ParentMessageCard({super.key, required this.body});
  final String body;

  @override
  Widget build(BuildContext context) => _RelayCard(
        icon: 'corner-down-right',
        name: 'Parent agent',
        kind: 'Message',
        body: body,
      );
}

class AssignmentCard extends StatelessWidget {
  const AssignmentCard({super.key, required this.assignment});
  final AssignmentEnvelope assignment;

  @override
  Widget build(BuildContext context) {
    final agent = assignment.agentId.trim();
    final done = assignment.definitionOfDone.trim();
    return _RelayCard(
      icon: 'inbox',
      kind: 'Assignment',
      title: agent.isEmpty ? 'Work assigned here' : 'Assigned to $agent',
      body: assignment.scope,
      brief: true,
      footer: done.isEmpty ? '' : 'Done when: $done',
    );
  }
}

class AmbientTurnCard extends StatefulWidget {
  const AmbientTurnCard({super.key, required this.turn});
  final AmbientTurn turn;

  @override
  State<AmbientTurnCard> createState() => _AmbientTurnCardState();
}

class _AmbientTurnCardState extends State<AmbientTurnCard> {
  bool _open = false;

  AmbientTurn get turn => widget.turn;

  String get _where {
    final os = turn.device.split('-').first;
    return switch (os) {
      'android' => 'Android',
      'ios' => 'iPhone',
      'macos' => 'Mac',
      'linux' => 'Linux',
      'windows' => 'Windows',
      _ => turn.device,
    };
  }

  bool get _hasDetail =>
      turn.context.isNotEmpty ||
      turn.interruptedReply.isNotEmpty ||
      turn.judged.isNotEmpty ||
      turn.addressed != null ||
      turn.userVoice != null;

  Widget _facts(String meta) {
    final line = Text(meta,
        textAlign: TextAlign.end,
        style: sans(kMobile ? 13 : 12, color: AppColors.fg3));
    if (!_hasDetail) {
      return Padding(
          padding: EdgeInsets.only(top: S.s4, right: S.s2), child: line);
    }
    return CardRowPress(
      expanded: _open,
      onTap: () {
        tapHaptic();
        setState(() => _open = !_open);
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: line),
            const SizedBox(width: 6),
            DisclosureChevron(
                open: _open, down: true, size: 14, color: AppColors.fg3),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final at = turn.at;
    final time = at == null ? '' : wallClock(at);
    final meta = [
      _where,
      if (time.isNotEmpty) time,
      if (turn.mode == 'passive') 'passive',
      if (turn.wake) 'wake word',
      if (turn.userVoice != null) 'voice ${(turn.userVoice! * 100).round()}%',
      if (turn.continuation) 'continuation',
      if (turn.interruptedReply.isNotEmpty) 'interrupted a reply',
      if (turn.context.isNotEmpty)
        '${turn.context.length} earlier ${turn.context.length == 1 ? 'line' : 'lines'}',
    ].join(' · ');
    final detail = sans(kMobile ? 13 : 13, height: 1.4, color: AppColors.fg3);
    return LayoutBuilder(builder: (context, box) {
      final inset = kMobile
          ? 48.0
          : (box.maxWidth.isFinite ? box.maxWidth * 0.18 : 140.0)
              .clamp(24.0, 140.0);
      return Padding(
        padding: EdgeInsets.only(left: inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: kMobile
                  ? EdgeInsets.fromLTRB(
                      S.of(15), S.of(10), S.of(15), S.of(11))
                  : const EdgeInsets.fromLTRB(11, 7, 11, 7),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                border: kMobile ? null : Border.all(color: AppColors.border),
                borderRadius: kMobile
                    ? BorderRadius.only(
                        topLeft: Radius.circular(R.of(20)),
                        topRight: Radius.circular(R.of(20)),
                        bottomLeft: Radius.circular(R.of(20)),
                        bottomRight: Radius.circular(R.sm),
                      )
                    : BorderRadius.circular(8),
              ),
              child: SelectionArea(
                child: Text(
                  turn.text,
                  textWidthBasis: TextWidthBasis.longestLine,
                  style: sans(
                    kMobile ? 16 : 13.5,
                    height: kMobile ? 24 / 16 : 21 / 13.5,
                    color: AppColors.fg1,
                  ),
                ),
              ),
            ),
            _facts(meta),
            Reveal(
              show: _open,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(height: S.s6),
                  if (turn.judged.isNotEmpty ||
                      turn.addressed != null ||
                      turn.userVoice != null)
                    Text(
                        [
                          if (turn.judged.isNotEmpty) 'Judged ${turn.judged}',
                          if (turn.userVoice != null)
                            'voice match ${(turn.userVoice! * 100).round()}%',
                          if (turn.addressed != null)
                            'reply expected ${(turn.addressed! * 100).round()}%',
                          if (turn.expects.isNotEmpty)
                            'answering a ${turn.expects} question',
                        ].join(' · '),
                        textAlign: TextAlign.end,
                        style: detail),
                  if (turn.interruptedReply.isNotEmpty) ...[
                    SizedBox(height: S.s4),
                    Text('Heard of its last reply: ${turn.interruptedReply}',
                        textAlign: TextAlign.end, style: detail),
                  ],
                  for (final line in turn.context) ...[
                    SizedBox(height: S.s4),
                    Text('Earlier, not sent: $line',
                        textAlign: TextAlign.end, style: detail),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    });
  }
}

class SpeakCard extends StatelessWidget {
  const SpeakCard({super.key, required this.text, this.expecting = ''});
  final String text;
  final String expecting;

  @override
  Widget build(BuildContext context) {
    final asking =
        expecting.isNotEmpty && expecting != 'none' && text.contains('?');
    return TranscriptCard(
      icon: 'volume',
      tone: asking ? Tone.accent : Tone.neutral,
      kind: 'Said aloud',
      status: asking ? 'Waiting for you' : null,
      body: text,
    );
  }
}

class WatchEnvelopeCard extends StatelessWidget {
  const WatchEnvelopeCard({super.key, required this.watch});
  final WatchEnvelope watch;

  @override
  Widget build(BuildContext context) {
    final error = watch.event == 'error';
    final n = watch.lines.length;
    final first = watch.lines.isEmpty ? '' : watch.lines.first.trim();
    return SignalRow(
      icon: error ? 'alert-triangle' : 'eye',
      tone: error ? SignalTone.danger : SignalTone.accent,
      text: error
          ? '**${watch.name}** is failing'
          : '**${watch.name}** updated \u00b7 $n new ${n == 1 ? 'line' : 'lines'}',
      sub: first.length > 100 ? '${first.substring(0, 99)}\u2026' : first,
    );
  }
}

class WakeNoteCard extends StatelessWidget {
  const WakeNoteCard({super.key, required this.note});
  final String note;

  @override
  Widget build(BuildContext context) => SignalRow(
        icon: 'clock',
        text: 'Woke on a note it left itself',
        sub: note,
      );
}

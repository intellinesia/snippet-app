import 'package:flutter/material.dart';

import '../api.dart';
import '../chat/ask_kit.dart';
import '../desk_attention.dart';
import '../models.dart';
import '../notification_text.dart';
import '../platform.dart';
import '../theme.dart';
import 'agent_questions_card.dart';
import 'agent_thread_cards.dart';

bool isAgentInboxSession(SessionInfo session, String agentId) =>
    agentIdFromInboxSessionId(session.id) == agentId;

SessionInfo? liveDeskAskSession(
  Iterable<SessionInfo> sessions,
  String agentId,
) {
  SessionInfo? best;
  for (final session in sessions) {
    if (!isAgentInboxSession(session, agentId)) continue;
    if (!deskAsk(session)) continue;
    if (best == null || session.lastActive > best.lastActive) best = session;
  }
  return best;
}

bool coordinationAskPendingForSession(
  Iterable<CoordinationEvent> events,
  SessionInfo liveSession,
) {
  final attention = liveSession.attention ?? const <String, dynamic>{};
  final list = events.toList();
  for (final event in list) {
    for (final kind in const ['approval', 'question']) {
      final raw = event.payload[kind];
      if (raw is! Map) continue;
      if ('${raw['session'] ?? ''}'.trim() != liveSession.id) continue;
      if (_stampedResolved(event.payload, raw)) continue;
      if (kind == 'question' && event.eventId.isNotEmpty) {
        final answered = list.any(
          (candidate) => candidate.payload['answer_to'] == event.eventId,
        );
        if (answered) continue;
      }
      if (_sameAsk(kind, raw, attention)) return true;
    }
  }
  return false;
}

String _askText(Object? value) =>
    '$value'.trim().replaceAll(RegExp(r'\s+'), ' ');

bool _sameAsk(String kind, Map<dynamic, dynamic> ask, Map<String, dynamic> live) {
  final idKey = kind == 'approval' ? 'approval_id' : 'question_id';
  final liveId = _askText(live[idKey] ?? live['id']);
  final relayedId = _askText(ask[idKey] ?? ask['id']);
  if (liveId.isNotEmpty && relayedId.isNotEmpty) return liveId == relayedId;
  if (kind == 'approval') {
    final liveTool = _askText(live['tool']);
    final relayedTool = _askText(ask['tool']);
    if (liveTool.isNotEmpty && relayedTool.isNotEmpty && liveTool != relayedTool) {
      return false;
    }
    final liveCommand = _askText(live['command']);
    final relayedCommand = _askText(ask['command']);
    if (liveCommand.isNotEmpty && relayedCommand.isNotEmpty) {
      return liveCommand == relayedCommand;
    }
    final liveText = _askText(live['text']);
    final relayedSummary = _askText(ask['summary']);
    if (liveText.isEmpty || relayedSummary.isEmpty) return true;
    return liveText == relayedSummary ||
        (liveCommand.isNotEmpty && liveCommand == relayedSummary);
  }
  final liveText = _askText(live['text']);
  final questions = ask['questions'];
  final relayedText = questions is List && questions.isNotEmpty && questions.first is Map
      ? _askText((questions.first as Map)['text'])
      : _askText(ask['text']);
  if (liveText.isEmpty || relayedText.isEmpty) return true;
  return liveText == relayedText;
}

bool _stampedResolved(Map<String, dynamic> payload, Map<dynamic, dynamic> ask) {
  final decision = payload['decision'] ?? ask['decision'];
  if (decision is Map && '${decision['outcome'] ?? ''}'.trim().isNotEmpty) {
    return true;
  }
  final outcome = ask['outcome'];
  if (outcome is Map && '${outcome['state'] ?? ''}'.trim().isNotEmpty) {
    return true;
  }
  final state = '${ask['status'] ?? ask['state'] ?? ''}'.trim().toLowerCase();
  return const {
    'approved',
    'approved_all',
    'approved_rule',
    'denied',
    'rejected',
    'answered',
    'skipped',
    'outdated',
    'expired',
    'timeout',
    'timed_out',
  }.contains(state);
}

class LiveDeskAskCard extends StatelessWidget {
  const LiveDeskAskCard({
    super.key,
    required this.session,
    required this.client,
    required this.agentId,
    required this.agentName,
    required this.onOpenDesk,
  });

  final SessionInfo session;
  final DaemonClient client;
  final String agentId;
  final String agentName;
  final VoidCallback onOpenDesk;

  static String _fingerprint(Map<dynamic, dynamic> attention) => [
    '${attention['type'] ?? ''}',
    '${attention['text'] ?? ''}',
    '${attention['command'] ?? ''}',
    '${attention['label'] ?? ''}',
    '${attention['more'] ?? ''}',
    '${attention['choices'] is List ? (attention['choices'] as List).length : ''}',
  ].join('|');

  static String _createdAt(SessionInfo session) {
    final at = session.lastActive;
    if (at <= 0) return '';
    final ms = at > 100000000000 ? at : at * 1000;
    return DateTime.fromMillisecondsSinceEpoch(
      ms,
      isUtc: true,
    ).toIso8601String();
  }

  CoordinationEvent _event(Map<String, dynamic> payload, String fingerprint) =>
      CoordinationEvent.fromJson({
        'event_id': 'live-desk-${session.id}-${fingerprint.hashCode}',
        'sequence': 0,
        'actor_kind': 'agent',
        'actor_id': agentId,
        'idempotency_key': 'live-desk-${session.id}',
        'created_at': _createdAt(session),
        'payload': payload,
      });

  Map<String, dynamic> _approval(Map<dynamic, dynamic> attention) {
    final fingerprint = _fingerprint(attention);
    final approval = <String, dynamic>{
      'session': session.id,
      'approval_id':
          attention['approval_id'] ??
          attention['id'] ??
          'live-${fingerprint.hashCode}',
      'tool': attention['tool'] ?? '',
      'summary': attention['text'] ?? '',
      'session_title': session.title,
    };
    for (final key in const [
      'command',
      'title',
      'reason',
      'rule',
      'index',
      'total',
      'task_id',
      'task_title',
    ]) {
      if (attention[key] != null) approval[key] = attention[key];
    }
    if (approval['title'] == null && attention['label'] != null) {
      approval['title'] = attention['label'];
    }
    return approval;
  }

  Map<String, dynamic>? _question(Map<dynamic, dynamic> attention) {
    final text = '${attention['text'] ?? ''}'.trim();
    if (text.isEmpty) return null;
    final rawMore = attention['more'];
    final more = rawMore is num ? rawMore.toInt() : 0;
    if (more > 0) return null;
    final choices = answerChoices(attention);
    final fingerprint = _fingerprint(attention);
    return {
      'session': session.id,
      'question_id':
          attention['question_id'] ??
          attention['id'] ??
          'live-${fingerprint.hashCode}',
      'session_title': session.title,
      'questions': [
        {
          'id': '0',
          'text': text,
          'answer_kind': choices.isEmpty
              ? {'kind': 'free_text'}
              : {
                  'kind': 'single_choice',
                  'choices': [
                    for (final choice in choices)
                      {'value': choice.$2, 'label': choice.$1},
                  ],
                },
        },
      ],
    };
  }

  Widget _linkCard(Map<dynamic, dynamic> attention, String type) {
    final rawMore = attention['more'];
    final more = rawMore is num ? rawMore.toInt() : 0;
    final lines = [
      '${attention['text'] ?? ''}'.trim(),
      if (more > 0)
        '+$more more question${more == 1 ? '' : 's'} in the desk session',
    ].where((line) => line.isNotEmpty).toList();
    final title = switch (type) {
      'approval' => 'Approval waiting in the desk session',
      'question' => 'Answer in the desk session',
      _ => '$agentName needs you',
    };
    final kind = switch (type) {
      'approval' => 'Approval',
      'question' => 'Question',
      _ => 'Needs you',
    };
    return DesktopAskCard(
      kindLabel: kind,
      title: title,
      meta: '$agentName · desk',
      payload: lines.isEmpty
          ? null
          : Text(
              lines.join('\n'),
              style: sans(12.5, height: 18 / 12.5, color: AppColors.fg2),
            ),
      actions: [
        AskButton(
          'Open desk',
          variant: AskButtonVariant.primary,
          onTap: onOpenDesk,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final attention = session.attention ?? const <String, dynamic>{};
    final type = '${attention['type'] ?? ''}'.trim().toLowerCase();
    final fingerprint = _fingerprint(attention);
    final request = type == 'approval' ? approvalOf(attention) : null;
    // A shortened request opens the desk, which has all of it.
    if (request != null && (kMobile || request.whole)) {
      final approval = _approval(attention);
      final event = _event({
        'body': '${attention['text'] ?? ''}',
        'approval': approval,
      }, fingerprint);
      return DeskApprovalCard(
        key: ValueKey('live-desk-approval-${session.id}-$fingerprint'),
        event: event,
        approval: approval,
        client: client,
        agentId: agentId,
      );
    }
    if (type == 'question') {
      final question = _question(attention);
      if (question != null) {
        final event = _event({
          'body': '${attention['text'] ?? ''}',
          'question': question,
        }, fingerprint);
        return AgentQuestionsCard(
          key: ValueKey('live-desk-question-${session.id}-$fingerprint'),
          event: event,
          question: question,
          client: client,
          events: const [],
          chatStyle: true,
        );
      }
    }
    return _linkCard(attention, type);
  }
}

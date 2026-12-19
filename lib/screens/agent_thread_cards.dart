import '../diagnostics.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../open_threads/chase_card.dart';
import '../open_threads/open_thread.dart' show chaseItems;
import '../approval_code.dart';
import '../chat/canvas_ask_card.dart';
import '../chat/chat_card.dart';
import '../mochi.dart';
import '../chat/decided_card.dart';
import '../chat/grouped_card.dart';
import '../markdown_preview.dart' show plainPreview;
import '../chat/chat_style.dart';
import '../media_views.dart';
import '../models.dart';
import '../notification_text.dart';
import '../panel.dart';
import '../platform.dart';
import '../session_quick_send.dart';
import '../settings_form.dart' show Grouped;
import '../shell_panel.dart';
import '../theme.dart';
import '../tool_activity.dart';
import '../transcript.dart';
import '../widgets.dart';
import 'agent_questions_card.dart';
import 'artifact_viewer.dart';
import 'presented_file_card.dart';
import 'session.dart' show SessionScreen;
import '../tap_detector.dart';
import '../chat/inline_refs.dart' show refBuilders, refInlineSyntaxes;
import '../clock.dart';
import 'tasks/task_checklist.dart' show TaskChecklistSection, TaskDetailUpdates;

String daemonRelativeUrl(DaemonClient client, String url) {
  final raw = url.trim();
  if (raw.isEmpty) return '';
  final parsed = Uri.parse(raw);
  if (parsed.hasScheme) return raw;
  final base = Uri.parse(client.baseUrl);
  return base.replace(
    path: parsed.path,
    queryParameters: {
      ...parsed.queryParameters,
      if (client.token.isNotEmpty &&
          !parsed.queryParameters.containsKey('token'))
        'token': client.token,
    },
  ).toString();
}

String? _eventTaskId(CoordinationEvent e) {
  final about = '${e.payload['about_task'] ?? ''}'.trim();
  if (about.isNotEmpty) return about;
  final tid = '${e.payload['task_id'] ?? ''}'.trim();
  if (tid.isNotEmpty) return tid;
  return null;
}

bool _isLatestForTask(
  CoordinationEvent e,
  String taskId,
  List<CoordinationEvent> events,
) {
  if (events.isEmpty) return true;
  CoordinationEvent? latest;
  for (final ev in events) {
    if (ev.actorKind == 'human') continue;
    if (_eventTaskId(ev) == taskId) latest = ev;
  }
  if (latest == null) return true;
  if (e.eventId.isNotEmpty && latest.eventId.isNotEmpty) {
    return e.eventId == latest.eventId;
  }
  return identical(e, latest) || e.sequence == latest.sequence;
}

Widget? agentThreadEventCard(
  CoordinationEvent e, {
  required DaemonClient client,
  required String agentId,
  List<CoordinationEvent> events = const [],
}) {
  final payload = e.payload;
  final chase = chaseItems(e);
  if (chase != null) {
    return OpenThreadChaseCard(
        key: ValueKey('chase-${e.eventId}'),
        event: e,
        items: chase,
        client: client);
  }
  if (!kMobile) {
    final canvasAsk = CanvasAskCard.payloadOf(payload);
    if (canvasAsk != null) {
      final quickSession =
          '${payload['session'] ?? canvasAsk['session'] ?? ''}';
      return CanvasAskCard(
        canvasAsk,
        client: client,
        session: quickSession.isEmpty ? null : quickSession,
        onAnswer: quickSession.isEmpty
            ? null
            : (value, {decision}) => quickSend(
                  client: client,
                  session: quickSession,
                  action: decision == 'approve'
                      ? const QuickApprove()
                      : decision == 'reject'
                          ? const QuickDeny()
                          : QuickAnswer(value),
                ),
      );
    }
  }
  final attachment = payload['attachment'];
  if (attachment is Map && attachment['kind'] == 'audio') {
    return _audioCard(e, attachment, client: client);
  }
  final artifact = payload['artifact'];
  if (artifact is Map) {
    return _artifactCard(e, artifact, client: client, agentId: agentId);
  }
  final question = payload['question'];
  if (question is Map) {
    if (question['questions'] is List) {
      return AgentQuestionsCard(
        event: e,
        question: question,
        client: client,
        events: events,
        chatStyle: true,
      );
    }
    return _questionCard(e, question, answer: payload['answer']);
  }
  final approval = payload['approval'];
  if (approval is Map) {
    if ('${approval['session'] ?? ''}'.isNotEmpty &&
        '${approval['approval_id'] ?? ''}'.isNotEmpty) {
      return DeskApprovalCard(
          event: e, approval: approval, client: client, agentId: agentId);
    }
    return _approvalCard(e, approval);
  }
  final taskResult = payload['task_result'];
  if (taskResult is Map) {
    return TaskResultCard(
      event: e,
      result: taskResult,
      client: client,
    );
  }
  final tools = payload['tool_activity'];
  if (tools is List && tools.isNotEmpty) {
    final items = tools.whereType<Map>().toList();
    if (items.isNotEmpty) {
      return _ToolActivityCard(
        items: items,
        agentId: e.actorId.isNotEmpty ? e.actorId : agentId,
      );
    }
  }
  final taskId = _eventTaskId(e);
  if (taskId != null && _isLatestForTask(e, taskId, events)) {
    return _TaskThreadCard(
      key: ValueKey('task-card-$taskId-${e.eventId}'),
      event: e,
      taskId: taskId,
      client: client,
    );
  }
  return null;
}

Widget _audioCard(
  CoordinationEvent e,
  Map<dynamic, dynamic> attachment, {
  required DaemonClient client,
}) {
  final relUrl = (attachment['url'] ?? '').toString().trim();
  final fallbackPath = (attachment['path'] ?? '').toString().trim();
  final resolvedUrl =
      relUrl.isNotEmpty ? daemonRelativeUrl(client, relUrl) : null;
  final durationMs = (attachment['duration_ms'] as num?)?.toInt();
  final duration = durationMs != null && durationMs > 0
      ? Duration(milliseconds: durationMs)
      : null;
  final fromAttachment = (attachment['transcript'] ?? '').toString().trim();
  final transcriptText =
      fromAttachment.isNotEmpty ? fromAttachment : e.body.trim();
  // One card per note: the phone draws it here around a bare player; the
  // desktop player is its own bordered card.
  return Container(
    constraints: BoxConstraints(maxWidth: kMobile ? 272 : 360),
    padding:
        kMobile ? EdgeInsets.fromLTRB(S.s8, S.s8, S.s12, S.s8) : EdgeInsets.zero,
    decoration: kMobile
        ? BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(ChatColors.radius),
          )
        : null,
    child: VoiceNote(
      client: client,
      ink: AppColors.fg1,
      path: fallbackPath,
      url: resolvedUrl,
      duration: duration,
      transcript: AudioTranscriptCard(
        items: [
          if (transcriptText.isNotEmpty) AudioTranscriptItem(transcriptText),
        ],
      ),
    ),
  );
}

Widget _artifactCard(
  CoordinationEvent e,
  Map<dynamic, dynamic> artifact, {
  required DaemonClient client,
  required String agentId,
}) {
  final id = (artifact['id'] ?? '').toString().trim();
  final rawSession = (artifact['session'] ?? '').toString().trim();
  final originSession = (e.payload['origin_session'] ?? '').toString().trim();
  final session = rawSession.isNotEmpty
      ? rawSession
      : (originSession.isNotEmpty ? originSession : 'inbox-$agentId');
  final rawTitle = (artifact['title'] ?? '').toString().trim();
  final title =
      rawTitle.isNotEmpty ? rawTitle : (id.isNotEmpty ? id : 'Artifact');
  final version = (artifact['version'] as num?)?.toInt() ?? 1;
  final kind = (artifact['kind'] ?? 'file').toString().trim();
  final caption = (artifact['caption'] ?? '').toString().trim();
  if (id.isEmpty) {
    final path = (artifact['path'] ?? artifact['url'] ?? '').toString().trim();
    if (path.isNotEmpty) {
      return PhoneBubbleWidth(
        child: PresentedFileCard(
          client: client,
          path: path,
          caption: title,
        ),
      );
    }
  }
  return PhoneBubbleWidth(
    child: ArtifactRow(
      client: client,
      session: session,
      id: id,
      version: version,
      title: title,
      kind: kind.isEmpty ? 'file' : kind,
      caption: caption,
    ),
  );
}

class _ChoiceItem {
  final String value;
  final String label;
  final String description;
  final bool recommended;
  const _ChoiceItem({
    required this.value,
    required this.label,
    required this.description,
    required this.recommended,
  });
}

List<_ChoiceItem> _parseChoices(Map<dynamic, dynamic> q, String kind) {
  final raw = q['choices'];
  if (raw is List && raw.isNotEmpty) {
    return [
      for (final c in raw.whereType<Map>())
        () {
          final label = (c['label'] ?? c['value'] ?? '').toString().trim();
          final value = (c['value'] ?? label).toString().trim();
          return _ChoiceItem(
            value: value,
            label: label.isEmpty ? value : label,
            description: (c['description'] ?? '').toString().trim(),
            recommended: c['recommended'] == true,
          );
        }(),
    ];
  }
  if (kind == 'yes_no') {
    return const [
      _ChoiceItem(
          value: 'yes', label: 'Yes', description: '', recommended: false),
      _ChoiceItem(
          value: 'no', label: 'No', description: '', recommended: false),
    ];
  }
  if (kind == 'confirm') {
    return const [
      _ChoiceItem(
          value: 'confirm',
          label: 'Confirm',
          description: '',
          recommended: false),
      _ChoiceItem(
          value: 'cancel',
          label: 'Cancel',
          description: '',
          recommended: false),
    ];
  }
  return const [];
}

Set<String> _answerTokens(Object? raw, {required bool multi}) {
  if (raw == null) return const {};
  if (raw is List) {
    return {
      for (final item in raw)
        if (item != null && '$item'.trim().isNotEmpty) '$item'.trim(),
    };
  }
  if (raw is Map) {
    final v =
        (raw['value'] ?? raw['label'] ?? raw['text'] ?? '').toString().trim();
    return v.isEmpty ? const {} : {v};
  }
  final s = '$raw'.trim();
  if (s.isEmpty) return const {};
  if (multi && s.contains(',')) {
    return {
      for (final part in s.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    };
  }
  return {s};
}

bool _choiceMatches(_ChoiceItem c, Set<String> tokens) {
  if (tokens.isEmpty) return false;
  final combined = '${c.label} (${c.value})';
  return tokens.contains(c.value) ||
      tokens.contains(c.label) ||
      tokens.contains(combined);
}

Widget _chatCardShell({
  required String icon,
  required String label,
  String? title,
  String? body,
  Widget? child,
  Widget? footer,
}) {
  final cleanTitle = title?.trim() ?? '';
  final cleanBody = body?.trim() ?? '';
  final hasBody =
      cleanTitle.isNotEmpty || cleanBody.isNotEmpty || child != null;
  if (!kMobile) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: hasBody
                ? BoxDecoration(
                    border: Border(bottom: BorderSide(color: AppColors.border)),
                  )
                : null,
            child: Row(
              children: [
                AppIcon(icon, size: 13, color: AppColors.fg2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12,
                        height: 16 / 12,
                        weight: FontWeight.w500,
                        color: AppColors.fg2),
                  ),
                ),
              ],
            ),
          ),
          if (hasBody)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (cleanTitle.isNotEmpty)
                    Text(
                      cleanTitle,
                      style: sans(13,
                          height: 18 / 13,
                          weight: FontWeight.w500,
                          color: AppColors.fg1),
                    ),
                  if (cleanBody.isNotEmpty) ...[
                    if (cleanTitle.isNotEmpty) const SizedBox(height: 3),
                    Text(
                      cleanBody,
                      style: sans(12, height: 17 / 12, color: AppColors.fg2),
                    ),
                  ],
                  if (child != null) ...[
                    const SizedBox(height: 10),
                    child,
                  ],
                ],
              ),
            ),
          if (footer != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: footer,
            ),
        ],
      ),
    );
  }
  return Container(
    width: double.infinity,
    padding: EdgeInsets.all(kMobile ? 12 : S.of(14)),
    decoration: BoxDecoration(
      color: kMobile ? AppColors.surface1 : AppColors.surface2,
      borderRadius: BorderRadius.circular(R.of(8)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            AppIcon(icon, size: 13, color: ChatColors.meta),
            SizedBox(width: S.s6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TS.caption(ChatColors.meta),
              ),
            ),
          ],
        ),
        if (cleanTitle.isNotEmpty) ...[
          SizedBox(height: S.s6),
          Text(
            cleanTitle,
            style: sans(
              13,
              weight: W.label,
              color: AppColors.fg1,
            ),
          ),
        ],
        if (cleanBody.isNotEmpty) ...[
          SizedBox(height: cleanTitle.isEmpty ? 6 : 4),
          Text(
            cleanBody,
            style: kMobile
                ? sans(12.5, height: 17 / 12.5, color: AppColors.fg2)
                : chatText(mine: false).copyWith(color: ChatColors.meta),
          ),
        ],
        if (child != null) ...[
          SizedBox(height: S.of(10)),
          child,
        ],
        if (footer != null) ...[
          SizedBox(height: S.s12),
          footer,
        ],
      ],
    ),
  );
}

Widget _chatPill({
  required String label,
  required bool primary,
  VoidCallback? onTap,
  bool disabled = false,
  String? badge,
}) {
  final bg = primary ? AppColors.fg1 : AppColors.surface3;
  final fg = primary ? AppColors.bg : AppColors.fg1;
  final pill = Opacity(
    opacity: disabled ? 0.5 : 1,
    child: Container(
      height: kMobile ? 36 : 30,
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: kMobile ? 12 : S.s12),
      decoration: BoxDecoration(
        color: kMobile && !primary ? AppColors.surface2 : bg,
        borderRadius: BorderRadius.circular(kMobile ? 6 : R.pill),
        border: kMobile && !primary ? Border.all(color: AppColors.line) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: sans(kMobile ? 12.5 : 13, weight: W.label, color: fg),
          ),
          if (badge != null && badge.isNotEmpty) ...[
            SizedBox(width: S.s6),
            Text(
              badge,
              style: TS.caption(fg.withValues(alpha: 0.8)),
            ),
          ],
        ],
      ),
    ),
  );
  if (onTap == null || disabled) return pill;
  return TapDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: pill,
  );
}

Widget _questionCard(
  CoordinationEvent e,
  Map<dynamic, dynamic> question, {
  Object? answer,
}) {
  final rawText = (question['text'] ?? '').toString().trim();
  final text = rawText.isNotEmpty ? rawText : e.body.trim();
  final kind = (question['kind'] ?? '').toString().trim();
  final choices = _parseChoices(question, kind);
  final effectiveAnswer = answer ?? question['answer'];
  final tokens = _answerTokens(effectiveAnswer, multi: kind == 'multi_choice');
  final hasAnswer = tokens.isNotEmpty;
  var anyMatched = false;
  for (final c in choices) {
    if (_choiceMatches(c, tokens)) anyMatched = true;
  }
  var primaryAssigned = false;
  bool claimPrimary(bool want) {
    if (!want || primaryAssigned) return false;
    primaryAssigned = true;
    return true;
  }

  return _chatCardShell(
    icon: 'help-circle',
    label: hasAnswer ? 'Question \u00b7 Answered' : 'Question',
    title: text.isNotEmpty ? text : null,
    child: (choices.isEmpty && !(hasAnswer && !anyMatched))
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (choices.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < choices.length; i++)
                      () {
                        final c = choices[i];
                        final selected = _choiceMatches(c, tokens);
                        final wantPrimary = selected ||
                            (!hasAnswer &&
                                (c.recommended ||
                                    ((kind == 'yes_no' || kind == 'confirm') &&
                                        i == 0)));
                        final badge = selected
                            ? 'Chosen'
                            : (!hasAnswer && c.recommended
                                ? 'Recommended'
                                : null);
                        final pill = _chatPill(
                          label: c.label,
                          primary: claimPrimary(wantPrimary),
                          badge: badge,
                        );
                        if (c.description.isEmpty) return pill;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            pill,
                            SizedBox(height: S.s2),
                            Padding(
                              padding: EdgeInsets.only(left: S.s4),
                              child: Text(
                                c.description,
                                style: chatText(mine: false)
                                    .copyWith(color: ChatColors.meta),
                              ),
                            ),
                          ],
                        );
                      }(),
                  ],
                ),
              if (hasAnswer && !anyMatched) ...[
                if (choices.isNotEmpty) SizedBox(height: S.s8),
                Text(
                  tokens.join(', '),
                  style: chatText(mine: false).copyWith(color: ChatColors.meta),
                ),
              ],
            ],
          ),
  );
}

Widget _approvalCard(CoordinationEvent e, Map<dynamic, dynamic> approval) {
  final command = (approval['command'] ?? '').toString().trim();
  final summary = (approval['summary'] ?? '').toString().trim();
  final raw = summary.isNotEmpty
      ? summary
      : (command.isNotEmpty ? command : e.body.trim());
  final parsed = ApprovalSummary.parse(
    raw,
    fullCommand: command.isNotEmpty ? command : null,
  );
  final state = switch ('${approval['status'] ?? ''}'.trim().toLowerCase()) {
    'approved' ||
    'allowed' ||
    'allow' ||
    'approve' ||
    'approve_all' ||
    'approved_rule' ||
    'approve_rule' =>
      'approved',
    'denied' || 'rejected' || 'deny' || 'reject' => 'declined',
    _ => 'waiting',
  };
  final from = [
    '${approval['task_title'] ?? ''}'.trim(),
    '${e.payload['context'] ?? ''}'.trim(),
  ].where((x) => x.isNotEmpty).join(' \u00b7 ');
  final isCommand = command.isNotEmpty;
  final title = isCommand
      ? (state == 'waiting' ? 'Run a command' : 'Ran a command')
      : (summary.isNotEmpty ? summary : parsed.headline('')).trim();
  return _approvalSegments(
    state: state,
    title: title,
    from: from,
    code: parsed.shownCommand,
    secrets: parsed.secrets,
    shell: isCommand,
  );
}

Widget _approvalSegments({
  required String state,
  required String title,
  required String from,
  required String code,
  List<String> secrets = const [],
  bool shell = false,
  Widget? trailing,
  List<Widget> extra = const [],
}) {
  final label = switch (state) {
    'approved' => 'Approved',
    'declined' => 'Declined',
    'outdated' => 'No longer waiting on this',
    _ => 'Waiting for approval',
  };
  final first = code.split('\n').first;
  if (!kMobile) {
    if (state != 'waiting') {
      final kind = switch (state) {
        'approved' => DecidedKind.approved,
        'outdated' => DecidedKind.outdated,
        'expired' => DecidedKind.expired,
        _ => DecidedKind.denied,
      };
      return DecidedCard(
        kind: kind,
        title: title,
        subtitle: [
          if (first.isNotEmpty) first,
          if (from.isNotEmpty) from,
        ].join(' · '),
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s2),
      child: DesktopAskCard(
        kindLabel: secrets.isNotEmpty ? 'Vault approval' : 'Approval',
        title: title,
        meta: from,
        payload: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (first.isNotEmpty)
              AskCommandPlate(code, maxLines: 3, shell: shell),
            if (secrets.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final name in secrets) AskVaultChip(name),
                ]),
              ),
            ...extra,
          ],
        ),
      ),
    );
  }
  return GroupedCard(segments: [
    GroupedCardHeader(
      icon: 'square-terminal',
      title: title,
      sub: from.isEmpty || state == 'outdated' ? label : '$label \u00b7 $from',
      trailing: trailing ??
          switch (state) {
            'approved' =>
              AppIcon('check-circle', size: Grouped.icon, color: AppColors.ok),
            'declined' =>
              AppIcon('x-circle', size: Grouped.icon, color: AppColors.danger),
            _ => null,
          },
    ),
    if (first.isNotEmpty)
      GroupedCardBody(
        child: Text(first,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: codeMono(kMobile ? 13 : 12, color: AppColors.fg2)),
      ),
    if (secrets.isNotEmpty)
      GroupedCardBody(
        child: Wrap(spacing: S.s6, runSpacing: S.s4, children: [
          for (final name in secrets)
            Tag(name, tone: Tone.run, icon: 'key', mono: true),
        ]),
      ),
    ...extra,
  ]);
}

class _TaskCardCache {
  static final Map<int, Map<String, Future<TaskItem?>>> _byScreen = {};

  static Map<String, Future<TaskItem?>> _mapFor(BuildContext context) {
    final screen = context.findAncestorStateOfType<State<StatefulWidget>>();
    final key = screen == null ? 0 : identityHashCode(screen);
    if (_byScreen.length > 32) _byScreen.clear();
    return _byScreen.putIfAbsent(key, () => {});
  }

  static Future<TaskItem?> fetch(
    BuildContext context,
    DaemonClient client,
    String taskId, {
    bool force = false,
  }) {
    final map = _mapFor(context);
    if (!force && map.containsKey(taskId)) return map[taskId]!;
    final fut = client
        .getTask(taskId)
        .then<TaskItem?>((t) => t)
        .catchError((_) => null);
    map[taskId] = fut;
    return fut;
  }

  static void put(BuildContext context, String taskId, TaskItem task) {
    _mapFor(context)[taskId] = Future<TaskItem?>.value(task);
  }
}

class _TaskThreadCard extends StatefulWidget {
  const _TaskThreadCard({
    super.key,
    required this.event,
    required this.taskId,
    required this.client,
  });

  final CoordinationEvent event;
  final String taskId;
  final DaemonClient client;

  @override
  State<_TaskThreadCard> createState() => _TaskThreadCardState();
}

class _TaskThreadCardState extends State<_TaskThreadCard> {
  Future<TaskItem?>? _future;
  TaskItem? _task;
  TaskDetailUpdates? _reviewUpdates;
  int _request = 0;
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  @override
  void didUpdateWidget(covariant _TaskThreadCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.taskId != widget.taskId ||
        oldWidget.client != widget.client) {
      _reviewUpdates?.dispose();
      _reviewUpdates = null;
      _task = null;
      _loaded = false;
      _busy = false;
      _error = null;
      _future = _load();
    }
  }

  Future<TaskItem?> _load({bool force = false}) async {
    final request = ++_request;
    final t = await _TaskCardCache.fetch(
      context,
      widget.client,
      widget.taskId,
      force: force,
    );
    if (mounted && request == _request) _apply(t);
    return t;
  }

  void _apply(TaskItem? t) {
    setState(() {
      _task = t;
      _loaded = true;
    });
    // Only open review cards need a live snapshot. Resolved tasks in a long
    // chat don't create subscriptions or repeatedly fetch historical tasks.
    if (t?.status != TaskStatus.inReview) {
      _reviewUpdates?.dispose();
      _reviewUpdates = null;
      return;
    }
    _reviewUpdates ??= TaskDetailUpdates(widget.client, widget.taskId, (fresh) {
      _TaskCardCache.put(context, widget.taskId, fresh);
      _apply(fresh);
    });
  }

  @override
  void dispose() {
    _reviewUpdates?.dispose();
    super.dispose();
  }

  static String _headerLabel(TaskItem task) {
    final base = switch (task.status) {
      TaskStatus.inReview => 'Task in review',
      _ => 'Task \u00b7 ${task.status.label}',
    };
    final age =
        _ageLabel(task.updatedAt.isNotEmpty ? task.updatedAt : task.createdAt);
    return age.isEmpty ? base : '$base \u00b7 $age';
  }

  static String _ageLabel(String raw) {
    final dt = DateTime.tryParse(raw.trim());
    if (dt == null) return '';
    final d = DateTime.now().toUtc().difference(dt.toUtc());
    if (d.isNegative || d.inMinutes < 1) return '';
    if (d.inHours < 1) return '${d.inMinutes} min';
    if (d.inHours < 48) return '${d.inHours} h';
    return '${d.inDays} d';
  }

  Future<void> _submitVerdict(
    String verdict, TaskItem seen, [
    List<String> findings = const [],
  ]) async {
    if (_busy || seen.id != widget.taskId) return;
    if (verdict == 'approve' && seen.checklistCompletionHold != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final nextStatus = await widget.client.submitTaskVerdict(
        widget.taskId,
        verdict,
        findings,
        seen.hasChecklist ? seen.checklist.revision : null,
      );
      if (!mounted) return;
      final current = _task;
      if (current != null) {
        final optimistic = current.movedTo(nextStatus);
        _TaskCardCache.put(context, widget.taskId, optimistic);
        setState(() => _task = optimistic);
      }
      final refreshed = await _load(force: true);
      if (!mounted) return;
      setState(() {
        if (refreshed != null) _task = refreshed;
        _busy = false;
      });
    } on TaskVerdictConflict catch (e) {
      if (!mounted) return;
      final refreshed = await _load(force: true);
      if (!mounted) return;
      setState(() {
        if (refreshed != null) _task = refreshed;
        _busy = false;
        _error =
            e.message.isNotEmpty ? e.message : 'Task is no longer in review.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _promptSendBack() async {
    final seen = _task;
    if (_busy || seen == null) return;
    final finding = await promptTaskReviewFinding(context);
    if (!mounted || finding == null || finding.trim().isEmpty) return;
    await _submitVerdict('changes', seen, [finding.trim()]);
  }

  Widget _fallbackBubble(BuildContext context) {
    final body = widget.event.body.trim();
    return ChatBubble(
      mine: false,
      tail: true,
      child: body.isEmpty
          ? const SizedBox.shrink()
          : MarkdownBody(
              data: unwrapCodedLinks(body),
              selectable: false,
              extensionSet: chatMarkdownExtensions,
              styleSheet: chatMarkdownStyle(context, mine: false),
              inlineSyntaxes: refInlineSyntaxes,
              builders: {'pre': PreBlockBuilder(), ...refBuilders},
              onTapLink: (txt, href, _) => openMarkdownLink(href, context, txt),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final task = _task;
    if (!_loaded || task == null || task.title.trim().isEmpty) {
      return _fallbackBubble(context);
    }
    final bodyText = widget.event.body.trim().isNotEmpty
        ? widget.event.body.trim()
        : ((task.currentStep ?? '').trim().isNotEmpty
            ? task.currentStep!.trim()
            : task.description.trim());
    final inReview = task.status == TaskStatus.inReview;
    final showFooter = inReview || _error != null;
    return _chatCardShell(
      icon: 'check-square',
      label: _headerLabel(task),
      title: task.title,
      body: bodyText.isNotEmpty ? bodyText : null,
      footer: !showFooter
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (inReview && task.hasChecklist)
                  TaskChecklistSection(task, compact: true),
                if (inReview)
                  !kMobile
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            AskButton('Send back',
                                variant: AskButtonVariant.secondary,
                                onTap: _busy ? null : _promptSendBack),
                            const SizedBox(width: 6),
                            AskButton('Approve',
                                variant: AskButtonVariant.primary,
                                busy: _busy,
                                onTap: _busy || task.checklistCompletionHold != null ? null : () => _submitVerdict('approve', task)),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(
                              child: _chatPill(
                                label: 'Accept',
                                primary: true,
                                disabled: _busy || task.checklistCompletionHold != null,
                                onTap: () => _submitVerdict('approve', task),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _chatPill(
                                label: 'Send back',
                                primary: false,
                                disabled: _busy,
                                onTap: _promptSendBack,
                              ),
                            ),
                          ],
                        ),
                if (_error != null) ...[
                  if (inReview) SizedBox(height: S.s6),
                  Text(
                    _error!,
                    style: TS.caption(AppColors.danger),
                  ),
                ],
              ],
            ),
    );
  }
}

Future<String?> promptTaskReviewFinding(BuildContext context) => showAppSheet<String>(
      context, title: 'Send back', maxWidth: 500, child: const _SendBackSheet());

class _SendBackSheet extends StatefulWidget {
  const _SendBackSheet();

  @override
  State<_SendBackSheet> createState() => _SendBackSheetState();
}

class _SendBackSheetState extends State<_SendBackSheet> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _controller.text.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppField(
          controller: _controller,
          hint: 'What needs changing?',
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          onSubmitted: (_) => _submit(),
        ),
        if (kMobile) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final q in const ['Needs tests', 'Smaller diff'])
              Semantics(
                button: true,
                label: q,
                excludeSemantics: true,
                child: TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    final t = _controller.text.trim();
                    _controller.text = t.isEmpty ? q : '$t. $q';
                    _controller.selection = TextSelection.collapsed(
                        offset: _controller.text.length);
                  },
                  // 32 high visual inside a 48 target.
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: AppColors.surface3,
                            borderRadius: BorderRadius.circular(16)),
                        child: Text(q, style: sans(13, color: AppColors.fg1)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ],
        SizedBox(height: kMobile ? S.s8 : 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Expanded(
              flex: kMobile ? 1 : 0,
              child: _chatPill(
                label: 'Cancel',
                primary: false,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            SizedBox(width: S.s8),
            Expanded(
              flex: kMobile ? 1 : 0,
              child: _chatPill(
                label: 'Send back',
                primary: true,
                disabled: !canSubmit,
                onTap: _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ToolActivityCard extends StatefulWidget {
  final List<Map<dynamic, dynamic>> items;
  final String agentId;
  const _ToolActivityCard({
    required this.items,
    this.agentId = '',
  });

  @override
  State<_ToolActivityCard> createState() => _ToolActivityCardState();
}

class _ToolActivityCardState extends State<_ToolActivityCard> {
  bool _open = false;

  static Map<String, dynamic> _argsFor(String name, String summary) {
    if (summary.isEmpty) return const {};
    return switch (toolBaseName(name)) {
      'change_files' => {
          'changes': [
            {'path': summary, 'action': 'replace'}
          ],
        },
      'read_file' || 'present_file' || 'view_image' || 'monitor' => {
          'path': summary,
        },
      'view_file' => {'AbsolutePath': summary},
      'web_search' || 'search_skills' || 'search_content' => {'query': summary},
      'web_read' => {'url': summary},
      'skill' => {'name': summary},
      'schedule_wake' || 'schedule_followup' => {'note': summary},
      'bash' => {'command': summary},
      _ => {'title': summary},
    };
  }

  static Map<String, dynamic>? _resultFor(Map item) {
    final status = (item['status'] ?? '').toString().trim().toLowerCase();
    // Keep error.code: a policy_rejected item is a skip, not a failure.
    final err = item['error'];
    final code = (err is Map ? err['code'] : item['error_code'] ?? item['code'])
        ?.toString();
    final message = err is Map ? err['message']?.toString() : null;
    final error = {
      'status': 'error',
      if (code != null && code.isNotEmpty)
        'error': {'code': code, if (message != null) 'message': message},
    };
    return switch (status) {
      'running' || 'pending' || 'in_progress' => null,
      _ when code == 'policy_rejected' => error,
      'error' || 'failed' => error,
      _ => const {'status': 'ok'},
    };
  }

  static String _displayActor(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Agent';
    return trimmed
        .split(RegExp(r'[-_\s]+'))
        .where((p) => p.isNotEmpty)
        .map((p) => '${p[0].toUpperCase()}${p.substring(1)}')
        .join(' ');
  }

  static String _summaryLine(
    List<Map<dynamic, dynamic>> items,
    String agentId, {
    required int failures,
    Set<int> skipped = const {},
  }) {
    var edited = 0;
    var ran = 0;
    var read = 0;
    var searched = 0;
    var other = 0;
    for (final (i, item) in items.indexed) {
      if (skipped.contains(i)) continue;
      final name = toolBaseName('${item['name'] ?? 'tool'}'.trim());
      switch (name) {
        case 'change_files':
          edited++;
        case 'bash':
        case 'manage_process':
          ran++;
        case 'read_file':
        case 'view_file':
        case 'view_image':
        case 'web_read':
          read++;
        case 'web_search':
        case 'search_skills':
        case 'search_content':
          searched++;
        default:
          other++;
      }
    }
    final parts = <String>[
      if (edited > 0) 'edited $edited ${edited == 1 ? 'file' : 'files'}',
      if (ran > 0) 'ran $ran ${ran == 1 ? 'command' : 'commands'}',
      if (read > 0) 'read $read ${read == 1 ? 'file' : 'files'}',
      if (searched > 0)
        'searched $searched ${searched == 1 ? 'time' : 'times'}',
      if (other > 0)
        'ran $other ${(edited + ran + read + searched) > 0 ? 'other ' : ''}${other == 1 ? 'tool' : 'tools'}',
    ];
    final actor = _displayActor(agentId);
    final count = items.length - skipped.length;
    final n = skipped.length;
    final base = parts.isNotEmpty
        ? '$actor ${parts.join(', ')}'
        : count > 0
            ? '$actor ran $count tool ${count == 1 ? 'call' : 'calls'}'
            : '$actor skipped $n tool ${n == 1 ? 'call' : 'calls'}';
    return [
      base,
      if (n > 0 && count > 0) '$n skipped',
      if (failures > 0) '$failures failed',
    ].join(' \u00b7 ');
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    var failures = 0;
    final skipped = <int>{};
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final name = (item['name'] ?? 'tool').toString().trim();
      final summary = (item['summary'] ?? '').toString().trim();
      final step = ToolStep(
          tool: name.isEmpty ? 'tool' : name,
          args: _argsFor(name, summary),
          result: _resultFor(item));
      if (step.failed) failures++;
      if (step.skipped) skipped.add(i);
      rows.add(DenseToolRow(
        step,
        key: ValueKey('agent-tool-$i-$name'),
        open: false,
        onOpenChanged: (_) {},
      ));
    }
    final summaryText = _summaryLine(items, widget.agentId,
        failures: failures, skipped: skipped);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatSystemLine(
          summaryText,
          action: (
            _open ? 'Hide' : 'Show',
            () => setState(() => _open = !_open),
          ),
        ),
        Reveal(
          show: _open,
          child: Padding(
            padding: EdgeInsets.only(top: S.s4),
            child: Stack(
              children: [
                Positioned(
                  left: 7.5,
                  top: 6,
                  bottom: 6,
                  width: 1,
                  child: ColoredBox(color: AppColors.border2),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A work session's approval, forwarded by its agent's desk. Only the human
/// decides, so the buttons go straight to the session.
class DeskApprovalCard extends StatefulWidget {
  const DeskApprovalCard({
    super.key,
    required this.event,
    required this.approval,
    required this.client,
    this.agentId = '',
  });

  final CoordinationEvent event;
  final Map<dynamic, dynamic> approval;
  final DaemonClient client;
  final String agentId;

  @override
  State<DeskApprovalCard> createState() => _DeskApprovalCardState();
}

class _DeskApprovalCardState extends State<DeskApprovalCard> {
  bool _busy = false;
  String? _localOutcome;

  Map<String, dynamic>? get _daemonDecision {
    final raw = widget.event.payload['decision'] ?? widget.approval['decision'];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  @override
  void didUpdateWidget(DeskApprovalCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        '${oldWidget.approval['approval_id'] ?? ''}'.trim() !=
            _s('approval_id')) {
      _localOutcome = null;
      _busy = false;
    }
  }

  String _s(String k) => '${widget.approval[k] ?? ''}'.trim();

  Future<void> _decide(bool approve, {bool rule = false}) async {
    setState(() => _busy = true);
    final ok = await quickSend(
      client: widget.client,
      session: _s('session'),
      action: !approve
          ? const QuickDeny(via: 'desk')
          : rule
              ? const QuickApproveRule(via: 'desk')
              : const QuickApprove(via: 'desk'),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _localOutcome = approve ? 'approved' : 'denied';
    });
    if (!ok) toast(context, 'Could not reach the session', danger: true);
  }

  @override
  Widget build(BuildContext context) {
    final summary =
        _s('summary').isNotEmpty ? _s('summary') : widget.event.body.trim();
    final fullCommand = _s('command');
    final parsed = ApprovalSummary.parse(summary,
        fullCommand: fullCommand.isEmpty ? null : fullCommand);
    final tool = _s('tool');
    final from = [
      if (_s('task_title').isNotEmpty) _s('task_title'),
      if (_s('session_title').isNotEmpty) _s('session_title'),
    ].join(' · ');
    final index = (widget.approval['index'] as num?)?.toInt();
    final total = (widget.approval['total'] as num?)?.toInt();
    final context_ = '${widget.event.payload['context'] ?? ''}'.trim();
    // The daemon's decision record wins; the stamped outcome covers older daemons.
    final decision = _daemonDecision;
    final stamped = widget.approval['outcome'];
    final stampedState =
        stamped is Map ? '${stamped['state'] ?? ''}'.trim() : '';
    final outcome = '${decision?['outcome'] ?? ''}'.trim().isNotEmpty
        ? '${decision!['outcome']}'.trim().toLowerCase()
        : (stampedState.isNotEmpty ? stampedState : (_localOutcome ?? ''))
            .toLowerCase();
    final title = parsed.headline(tool);
    // Commands read as themselves; other requests keep their headline.
    final isCommand = parsed.shownCommand.isNotEmpty && tool == 'bash';
    final line = isCommand ? parsed.shownCommand.split('\n').first : title;
    if (outcome.isNotEmpty) {
      final kind = switch (outcome) {
        'outdated' => DecidedKind.outdated,
        'expired' || 'timeout' || 'timed_out' => DecidedKind.expired,
        'approved' || 'approved_all' || 'approved_rule' => DecidedKind.approved,
        'denied' => DecidedKind.denied,
        _ => DecidedKind.denied,
      };
      return _approvalSegments(
        state: switch (kind) {
          DecidedKind.approved => 'approved',
          DecidedKind.outdated => 'outdated',
          DecidedKind.expired => 'expired',
          _ => 'declined',
        },
        title: isCommand ? 'Ran a command' : line,
        from: from,
        code: isCommand ? parsed.shownCommand : '',
        shell: isCommand,
      );
    }
    final taskId = _s('task_id');
    final head = [
      if (taskId.isNotEmpty) taskId,
      if (_s('task_title').isNotEmpty) _s('task_title'),
      if (_s('session_title').isNotEmpty) _s('session_title'),
    ].join(' \u00b7 ');
    final counter = total != null && total > 1 && index != null
        ? (kMobile ? '$index of $total' : '$total waiting')
        : null;
    final asked = approvalTitle(widget.approval['title']);
    final reason = _s('reason');
    final ruleLabel = parsed.secrets.isEmpty ? approvalRuleLabel(widget.approval['rule']) : null;
    final multiline = parsed.shownCommand.contains('\n');
    final where = head.isNotEmpty ? head : from;
    if (!kMobile) {
      final at = DateTime.tryParse(widget.event.createdAt)?.toLocal();
      final time = at == null ? '' : wallClock(at);
      final actor = widget.agentId.isNotEmpty
          ? widget.agentId
          : widget.event.actorId.trim();
      final metaParts = [
        if (actor.isNotEmpty) actor,
        if (time.isNotEmpty) time,
        if (counter != null) counter,
      ];
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s2),
        child: DesktopAskCard(
          kindLabel: parsed.secrets.isNotEmpty ? 'Vault approval' : 'Approval',
          title: asked ?? (isCommand ? 'Run a command?' : title),
          meta: metaParts.join(' · '),
          payload: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (parsed.shownCommand.isNotEmpty)
                AskCommandPlate(parsed.shownCommand,
                    maxLines: multiline ? 8 : 3, shell: isCommand),
              if (reason.isNotEmpty || context_.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(
                      top: parsed.shownCommand.isNotEmpty ? 8 : 0),
                  child: Text(
                      [reason, context_].where((x) => x.isNotEmpty).join('\n'),
                      style:
                          sans(12.5, height: 18 / 12.5, color: AppColors.fg3)),
                ),
              if (parsed.secrets.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final name in parsed.secrets) AskVaultChip(name),
                  ]),
                ),
            ],
          ),
          actions: [
            if (ruleLabel != null)
              AskButton('Always allow $ruleLabel',
                  variant: AskButtonVariant.ghost,
                  onTap: _busy ? null : () => _decide(true, rule: true)),
            AskButton('Deny',
                variant: AskButtonVariant.secondary,
                onTap: _busy ? null : () => _decide(false)),
            AskButton('Approve', busy: _busy,
                variant: AskButtonVariant.primary,
                onTap: () => _decide(true)),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s2),
      child: GroupedCard(segments: [
        GroupedCardHeader(
          icon: parsed.secrets.isNotEmpty ? 'lock-key' : 'square-terminal',
          title: asked ?? (isCommand ? 'Run a command' : title),
          sub: where.isEmpty
              ? 'Waiting for approval'
              : 'Waiting for approval \u00b7 $where',
          trailing: counter == null ? null : ChatCardPill(counter),
        ),
        if (parsed.shownCommand.isNotEmpty)
          GroupedCardBody(
            child: multiline
                ? ApprovalCode(code: parsed.shownCommand, collapsedLines: 4)
                : isCommand
                    ? SelectableText.rich(calmShellSpan(parsed.shownCommand,
                        size: kMobile ? 13 : 12, height: 1.6))
                    : SelectableText(parsed.shownCommand,
                        maxLines: 3,
                        style:
                            codeMono(kMobile ? 13 : 12, color: AppColors.fg1)),
          ),
        if (reason.isNotEmpty || context_.isNotEmpty)
          GroupedCardBody(
            text: [reason, context_].where((x) => x.isNotEmpty).join('\n'),
          ),
        if (parsed.secrets.isNotEmpty)
          GroupedCardBody(
            child: Wrap(spacing: S.s6, runSpacing: S.s4, children: [
              for (final name in parsed.secrets)
                Tag(name, tone: Tone.run, icon: 'key', mono: true),
            ]),
          ),
        GroupedCardBody(
          child: _DeskDecideButtons(
            agentId: widget.agentId.isNotEmpty
                ? widget.agentId
                : widget.event.actorId,
            busy: _busy,
            onDeny: () => _decide(false),
            onApprove: () => _decide(true),
            link: ruleLabel == null
                ? null
                : 'Always allow $ruleLabel in this session',
            onLink: () => _decide(true, rule: true),
          ),
        ),
      ]),
    );
  }
}

/// Deny and Approve side by side, full width on the phone and compact on
/// desktop.
class _DeskDecideButtons extends StatelessWidget {
  const _DeskDecideButtons(
      {required this.busy,
      required this.onDeny,
      required this.onApprove,
      this.agentId = '',
      this.link,
      this.onLink});

  final String agentId;
  final bool busy;
  final VoidCallback onDeny;
  final VoidCallback onApprove;

  /// Quiet text action: centred under the buttons on the phone, on the left
  /// of the row on desktop.
  final String? link;
  final VoidCallback? onLink;

  Widget _link() => Semantics(
        button: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : onLink,
          child: Padding(
            padding: kMobile
                ? EdgeInsets.only(top: S.of(10))
                : const EdgeInsets.only(right: 12),
            child: Text(link!,
                textAlign: TextAlign.center,
                maxLines: kMobile ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: sans(kMobile ? 13 : 12,
                    color: busy ? AppColors.fgDisabled : AppColors.fg3)),
          ),
        ),
      );

  Color? get _tint {
    return agentId.isEmpty ? null : agentTintFor(agentId);
  }

  Color get _tintInk {
    final t = _tint;
    if (t == null) return AppColors.accentFg;
    return t.computeLuminance() > 0.45 ? const Color(0xFF14141A) : Colors.white;
  }

  Widget _btn(String label, VoidCallback onTap, {required bool primary}) {
    final h = kMobile ? 44.0 : 30.0;
    final btn = Pressable(
      kind: PressKind.button,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: Container(
          height: h,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: kMobile ? S.s8 : S.s16),
          decoration: BoxDecoration(
            color: primary ? _tint ?? AppColors.accent : AppColors.surface3,
            borderRadius: BorderRadius.circular(R.card),
          ),
          child: Text(label,
              style: sans(kMobile ? 15 : 13,
                  weight: W.label, color: primary ? _tintInk : AppColors.fg1)),
        ),
      ),
    );
    return Semantics(
        button: true,
        enabled: !busy,
        label: label,
        child: Opacity(opacity: busy ? 0.5 : 1, child: btn));
  }

  @override
  Widget build(BuildContext context) {
    final deny = _btn('Deny', onDeny, primary: false);
    final approve = _btn('Approve', onApprove, primary: true);
    if (kMobile) {
      return ApprovalDecideButtons(
        busy: busy,
        onAllowOnce: onApprove,
        onDeny: onDeny,
        onAlways: link == null ? null : onLink,
      );
    }
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      if (link != null)
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: _link()),
        ),
      deny,
      SizedBox(width: S.s8),
      approve,
    ]);
  }
}

/// Compact summary card for a completed, blocked, or failed task.
class TaskResultCard extends StatelessWidget {
  const TaskResultCard({
    super.key,
    required this.event,
    required this.result,
    required this.client,
  });

  final CoordinationEvent event;
  final Map<dynamic, dynamic> result;
  final DaemonClient client;

  String _s(String key) => '${result[key] ?? ''}'.trim();

  (String, String, Color) _status() => switch (_s('status').toLowerCase()) {
        'done' => ('Task done', 'check-circle', AppColors.ok),
        'blocked' => ('Task blocked', 'alert-circle', AppColors.run),
        'failed' => ('Task failed', 'x-circle', AppColors.danger),
        final other when other.isNotEmpty => (
            'Task ${other.toLowerCase()}',
            'clock',
            AppColors.fg3,
          ),
        _ => ('Task', 'clock', AppColors.fg3),
      };

  String _date() {
    final t = DateTime.tryParse(event.createdAt)?.toLocal();
    if (t == null) return '';
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return '${t.day} ${m[t.month - 1]}';
  }

  void _openSession(BuildContext context, String sessionId, String title) {
    if (sessionId.isEmpty) return;
    Diag.crumb('task card tap -> $sessionId "$title"');
    final tab = openSessionInTab;
    if (!kMobile && tab != null) {
      tab(client, sessionId, title);
      return;
    }
    final open =
        context.findAncestorWidgetOfExactType<SessionScreen>()?.onOpenSession;
    if (open != null) {
      open(sessionId, title, null);
      return;
    }
    presentScreen(
      context,
      builder: (_, close) => SessionScreen(
        client: client,
        sessionId: sessionId,
        title: title,
        onMenu: close,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawTitle = _s('title');
    final fallback = event.body.trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (fallback.isNotEmpty ? fallback : 'Task result');
    final rawSummary = _s('summary');
    final summary = rawSummary.isNotEmpty
        ? rawSummary
        : (rawTitle.isNotEmpty && fallback != rawTitle ? fallback : '');
    final sessionId = _s('session_id');
    final (statusLabel, icon, color) = _status();
    final date = _date();
    final tap = sessionId.isEmpty
        ? null
        : () => _openSession(context, sessionId, title);
    final plain = plainPreview(summary);
    if (!kMobile) {
      final statusKey = _s('status').toLowerCase();
      final blocked = statusKey == 'blocked';
      final (badgeBg, badgeFg) = switch (statusKey) {
        'done' => (
            AppColors.diffAddFg.withValues(alpha: 0.13),
            AppColors.diffAddFg,
          ),
        'blocked' => (AppColors.run.withValues(alpha: 0.13), AppColors.run),
        'failed' => (
            AppColors.danger.withValues(alpha: 0.13),
            AppColors.danger,
          ),
        _ => (AppColors.surface2, AppColors.fg3),
      };
      return Material(
        color: AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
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
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: AppIcon(icon, size: 11, color: badgeFg),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(statusLabel,
                        style: sans(11,
                            height: 15 / 11,
                            weight: FontWeight.w500,
                            color: badgeFg)),
                  ),
                  const Spacer(),
                  if (date.isNotEmpty)
                    Text(date,
                        style: sans(11.5,
                            height: 15 / 11.5, color: AppColors.fg3)),
                  if (sessionId.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    AppIcon('chevron-right', size: 13, color: AppColors.fg3),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13,
                            height: 18 / 13,
                            weight: FontWeight.w500,
                            color: AppColors.fg1)),
                    if (plain.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(plain,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: blocked
                              ? codeMono(11.5,
                                  height: 17 / 11.5, color: AppColors.fg2)
                              : sans(12,
                                  height: 17 / 12, color: AppColors.fg2)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return GroupedCard(segments: [
      GroupedCardHeader(
        icon: icon,
        iconColor: color,
        title: title,
        sub: date.isEmpty ? statusLabel : '$statusLabel \u00b7 $date',
        trailing: sessionId.isEmpty ? null : GroupedCardHeader.chevron(),
        onTap: tap,
      ),
      if (plain.isNotEmpty)
        GroupedCardBody(text: plain, maxLines: 2, onTap: tap),
    ]);
  }
}

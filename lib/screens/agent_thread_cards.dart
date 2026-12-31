import '../desk/reader/artifact_stack.dart';
import '../desk/reader/picture_stack.dart' show StackItem;
import '../diagnostics.dart';
import 'package:flutter/material.dart';
import '../chat/fold_card.dart';
import '../chat/brief_disclosure.dart';
import '../plain_error.dart';
import '../screens/tasks/task_common.dart';

import '../api.dart';
import '../approval_answers.dart';
import '../open_threads/chase_card.dart';
import '../open_threads/open_thread.dart' show chaseItems;
import '../approval_code.dart';
import '../desk/approval_card.dart';
import '../desk/desk_seam.dart';
import '../chat/canvas_ask_card.dart';
import '../chat/chat_card.dart';
import '../mochi.dart';
import '../chat/decided_card.dart';
import '../chat/grouped_card.dart';
import '../chat/chat_style.dart';
import '../chat/message_body.dart' show ChatMessageBody;
import '../desk/reader/reader_bubble.dart' show ReaderBubble;
import '../desk/reader/density.dart' show kInlineIconGap;
import '../desk/desk_status_row.dart'
    show DeskGlyph, DeskStatusGlyph, DeskStatusInk;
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
import 'tasks/task_checklist.dart' show TaskChecklistSection, TaskDetailUpdates;
import '../error_text.dart';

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
  return VoiceNote(
    client: client,
    path: fallbackPath,
    url: resolvedUrl,
    duration: duration,
    words: transcriptText,
  );
}

/// An artifact message as one card of a stack: the artifact, or the file it
/// names when it has no id. Null when it names neither.
({StackItem item, StackArtifact? artifact})? artifactStackPart(
    CoordinationEvent e, String agentId) {
  final artifact = e.payload['artifact'];
  if (artifact is! Map) return null;
  final id = (artifact['id'] ?? '').toString().trim();
  final rawSession = (artifact['session'] ?? '').toString().trim();
  final originSession = (e.payload['origin_session'] ?? '').toString().trim();
  final session = rawSession.isNotEmpty
      ? rawSession
      : (originSession.isNotEmpty ? originSession : 'inbox-$agentId');
  final rawTitle = (artifact['title'] ?? '').toString().trim();
  final title =
      rawTitle.isNotEmpty ? rawTitle : (id.isNotEmpty ? id : 'Artifact');
  if (id.isEmpty) {
    final path = (artifact['path'] ?? artifact['url'] ?? '').toString().trim();
    if (path.isEmpty) return null;
    return (item: (path: path, caption: title), artifact: null);
  }
  final kind = (artifact['kind'] ?? 'file').toString().trim();
  final a = (
    session: session,
    id: id,
    version: (artifact['version'] as num?)?.toInt() ?? 1,
    title: title,
    kind: kind.isEmpty ? 'file' : kind,
    caption: (artifact['caption'] ?? '').toString().trim(),
  );
  return (item: stackItemOf(a), artifact: a);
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
  VoidCallback? onTitle,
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
        borderRadius: BorderRadius.circular(kCardRadius),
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
                    _shellTitle(
                      cleanTitle,
                      onTitle,
                      style: sans(13,
                          height: 18 / 13,
                          weight: FontWeight.w500,
                          color: AppColors.fg1),
                    ),
                  if (cleanBody.isNotEmpty) ...[
                    if (cleanTitle.isNotEmpty) const SizedBox(height: 3),
                    CardMarkdownBody(
                      body: cleanBody,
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
      borderRadius: BorderRadius.circular(kCardRadius),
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
          _shellTitle(
            cleanTitle,
            onTitle,
            style: sans(
              13,
              weight: W.label,
              color: AppColors.fg1,
            ),
          ),
        ],
        if (cleanBody.isNotEmpty) ...[
          SizedBox(height: cleanTitle.isEmpty ? 6 : 4),
          CardMarkdownBody(
            body: cleanBody,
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
        command: code,
        subtitle: from,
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

  /// Desktop: a finding that did not send.
  String _unsentFinding = '';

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
      _unsentFinding = '';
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

  Future<void> _submitVerdict(
    String verdict,
    TaskItem seen, [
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
      _unsentFinding = '';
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
        _error = !kMobile
            ? 'This task changed. Check it, then decide again.'
            : e.message.isNotEmpty
                ? e.message
                : 'Task is no longer in review.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = kMobile
            ? thrownText(e)
            : verdict == 'approve'
                ? "Couldn't approve this task. Try again."
                : "Couldn't send it back. Your note is kept.";
      });
    }
  }

  Future<void> _promptSendBack() async {
    final seen = _task;
    if (_busy || seen == null) return;
    final finding =
        await promptTaskReviewFinding(context, initial: _unsentFinding);
    if (!mounted || finding == null || finding.trim().isEmpty) return;
    if (!kMobile) _unsentFinding = finding.trim();
    await _submitVerdict('changes', seen, [finding.trim()]);
  }

  Widget _fallbackBubble(BuildContext context) {
    final body = widget.event.body.trim();
    if (!kMobile) {
      return body.isEmpty
          ? const SizedBox.shrink()
          : ReaderBubble(
              mine: false,
              name: '',
              child: ChatMessageBody(
                  client: widget.client, body: body, mine: false));
    }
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
    void open() => openTaskDetail(context, widget.client, widget.taskId);
    if (!showFooter) {
      return TaskGoCard(
          status: task.status.label,
          title: task.title,
          reason: bodyText,
          onOpen: open,
          client: widget.client);
    }
    // In review: the same quiet line and words, with the review's
    // checklist and buttons under the words.
    return TaskGoCard(
      status: task.status.label,
      title: task.title,
      reason: bodyText,
      onOpen: open,
      client: widget.client,
      footer: Column(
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
                      const SizedBox(width: 8),
                      AskButton('Approve',
                          variant: AskButtonVariant.primary,
                          busy: _busy,
                          onTap: _busy || task.checklistCompletionHold != null
                              ? null
                              : () => _submitVerdict('approve', task)),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: _chatPill(
                          label: 'Approve',
                          primary: true,
                          disabled:
                              _busy || task.checklistCompletionHold != null,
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
            ErrorText(
              _error!,
              style: TS.caption(AppColors.danger),
            ),
          ],
        ],
      ),
    );
  }
}

/// [initial] is a finding that did not send, ready to try again.
Future<String?> promptTaskReviewFinding(BuildContext context,
        {String initial = ''}) =>
    showAppSheet<String>(context,
        title: 'Send back',
        maxWidth: 500,
        child: _SendBackSheet(initial: initial));

class _SendBackSheet extends StatefulWidget {
  const _SendBackSheet({this.initial = ''});

  final String initial;

  @override
  State<_SendBackSheet> createState() => _SendBackSheetState();
}

class _SendBackSheetState extends State<_SendBackSheet> {
  late final _controller = TextEditingController(text: widget.initial);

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
    if (code == 'policy_rejected' ||
        err != null ||
        item['error_code'] != null) {
      return error;
    }
    return switch (status) {
      'ok' || 'success' || 'succeeded' || 'completed' || 'done' => const {
          'status': 'ok'
        },
      'error' || 'failed' => error,
      _ => null,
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

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    var failures = 0, skipped = 0, completed = 0, pending = 0, unknown = 0;
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final name = (item['name'] ?? 'tool').toString().trim();
      final summary = (item['summary'] ?? '').toString().trim();
      final step = ToolStep(
          tool: name.isEmpty ? 'tool' : name,
          args: _argsFor(name, summary),
          result: _resultFor(item));
      final status = '${item['status'] ?? ''}'.trim().toLowerCase();
      if (step.skipped) {
        skipped++;
      } else if (step.failed) {
        failures++;
      } else if (!step.running) {
        completed++;
      } else if (const {'running', 'pending', 'in_progress'}.contains(status)) {
        pending++;
      } else {
        unknown++;
        rows.add(Text('$name: result unavailable',
            style: sans(12, color: AppColors.fg2)));
        continue;
      }
      rows.add(DenseToolRow(
        step,
        key: ValueKey('agent-tool-$i-$name'),
        open: false,
        onOpenChanged: (_) {},
      ));
    }
    final count = items.length;
    final outcomes = [
      if (completed > 0) '$completed completed',
      if (failures > 0) '$failures failed',
      if (pending > 0) '$pending pending',
      if (skipped > 0) '$skipped skipped',
      if (unknown > 0) '$unknown without a result',
    ];
    final summaryText =
        "${_displayActor(widget.agentId)} · $count tool ${count == 1 ? 'call' : 'calls'} · ${outcomes.join(', ')}";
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

  /// The answer that did not arrive: 'approve', 'approve_rule' or 'deny'.
  String? _failed;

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
      _localOutcome = _failed = null;
      _busy = false;
    }
  }

  String _s(String k) => '${widget.approval[k] ?? ''}'.trim();

  @override
  void initState() {
    super.initState();
    if (!kMobile) ApprovalAnswers.instance.addListener(_onAnswers);
  }

  @override
  void dispose() {
    ApprovalAnswers.instance.removeListener(_onAnswers);
    super.dispose();
  }

  void _onAnswers() {
    if (mounted) setState(() {});
  }

  ApprovalAnswer? get _shared =>
      ApprovalAnswers.instance.of(_s('session'), _s('approval_id'));

  Future<void> _decide(bool approve, {bool rule = false}) async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    final ok = await quickSend(
      client: widget.client,
      session: _s('session'),
      action: !approve
          ? const QuickDeny(via: 'desk')
          : rule
              ? const QuickApproveRule(via: 'desk')
              : const QuickApprove(via: 'desk'),
      // A made-up id only keys the live card.
      requestId:
          _s('approval_id').startsWith('live-') ? null : _s('approval_id'),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _localOutcome = approve ? 'approved' : 'denied';
      } else if (!kMobile) {
        _failed = !approve ? 'deny' : (rule ? 'approve_rule' : 'approve');
      }
    });
    if (!ok && kMobile)
      toast(context, 'Could not send. Open the session to answer.',
          danger: true);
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
    final shared = _shared;
    final here = shared != null && shared.sent
        ? (shared.denied ? 'denied' : 'approved')
        : _localOutcome ?? '';
    final stamped = widget.approval['outcome'];
    final stampedState =
        stamped is Map ? '${stamped['state'] ?? ''}'.trim() : '';
    final outcome = '${decision?['outcome'] ?? ''}'.trim().isNotEmpty
        ? '${decision!['outcome']}'.trim().toLowerCase()
        : (stampedState.isNotEmpty ? stampedState : here).toLowerCase();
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
        title: !isCommand
            ? line
            : kMobile
                ? 'Ran a command'
                : 'Run a command',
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
    final ruleLabel = parsed.secrets.isEmpty
        ? approvalRuleLabel(widget.approval['rule'])
        : null;
    final multiline = parsed.shownCommand.contains('\n');
    final where = head.isNotEmpty ? head : from;
    if (!kMobile) {
      final at = DateTime.tryParse(widget.event.createdAt);
      // The session has the whole request when this card was sent part of it.
      final tab = openSessionInTab;
      final session = _s('session');
      void review() {
        if (tab == null || session.isEmpty) return;
        DeskSeam.instance.requestApprovalFocus('session:$session');
        tab(widget.client, session, _s('session_title'));
      }

      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s2),
        child: ApprovalCard(
          words: (
            title: asked == null
                ? (isCommand ? 'Run a command?' : title)
                : _s('title'),
            reason: [reason, context_].where((x) => x.isNotEmpty).join('\n'),
            command: parsed.shownCommand,
            secrets: parsed.secrets,
            count: total != null && total > 1 && index != null
                ? '$index of $total'
                : null,
            at: at == null ? 0 : at.millisecondsSinceEpoch ~/ 1000,
          ),
          footer: ApprovalFooter(
            icons: true,
            denyToo: true,
            onReview: parsed.whole ? null : review,
            state: ApprovalSend.of(shared,
                busy: _busy,
                failed: _failed,
                offline:
                    ApprovalAnswers.instance.offline(widget.client.baseUrl),
                kinds: const {'approve', 'approve_rule', 'deny'}),
            left: ruleLabel == null
                ? null
                : ApprovalAlways('Always allow $ruleLabel',
                    onTap: () => _decide(true, rule: true)),
            // Retry sends what was first pressed.
            onDecide: (ok) => _decide(ok,
                rule: ok && (shared?.kind ?? _failed) == 'approve_rule'),
          ),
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
        : (fallback.isNotEmpty ? firstWords(fallback) : 'Task result');
    final summary = _s('summary');
    final taskId =
        _s('task_id').isNotEmpty ? _s('task_id') : (_eventTaskId(event) ?? '');
    final sessionId = _s('session_id');
    final status = _s('status').replaceAll('_', ' ').toLowerCase();
    return TaskGoCard(
      client: client,
      status: status.isEmpty
          ? ''
          : '${status[0].toUpperCase()}${status.substring(1)}',
      title: title,
      reason: summary.isNotEmpty
          ? summary
          : (rawTitle.isNotEmpty && fallback != rawTitle ? fallback : ''),
      onOpen: taskId.isNotEmpty
          ? () => openTaskDetail(context, client, taskId)
          : sessionId.isEmpty
              ? null
              : () => _openSession(context, sessionId, title),
    );
  }
}

/// A task update in a chat: one quiet line that names the task and where it
/// stands, then the agent's own words as an ordinary message. The line
/// opens the task. An update with no words is the line alone.
class TaskGoCard extends StatelessWidget {
  const TaskGoCard({
    super.key,
    required this.status,
    required this.title,
    this.reason = '',
    this.onOpen,
    this.client,
    this.footer,
  });

  final String status;
  final String title;

  /// The agent's words, shown as its message under the line.
  final String reason;
  final VoidCallback? onOpen;
  final DaemonClient? client;

  /// Under the words, such as a review's buttons.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final words = reason.trim();
    return Column(
      key: const ValueKey('task-update'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // A little air above, so the line reads as its own message.
          padding: const EdgeInsets.only(top: 2),
          child: TaskStatusLine(status: status, title: title, onOpen: onOpen),
        ),
        if (words.isNotEmpty) ...[
          SizedBox(height: kMobile ? 6 : 4),
          // The phone caps an agent's bubble short of the far edge.
          Padding(
            padding: EdgeInsets.only(right: kMobile ? 24 : 0),
            child: agentWords(context, client, words),
          ),
        ],
        if (footer != null) ...[
          const SizedBox(height: 10),
          footer!,
        ],
      ],
    );
  }
}

/// The status glyph and colour for a task's status word.
(DeskGlyph, Color) taskStatusLook(String status) =>
    switch (status.toLowerCase()) {
      'blocked' => (DeskGlyph.blocked, DeskStatusInk.blocked),
      'failed' => (DeskGlyph.failed, DeskStatusInk.blocked),
      'needs input' || 'needs you' || 'in review' || 'review' => (
          DeskGlyph.needs,
          DeskStatusInk.needs
        ),
      'working' || 'in progress' || 'running' => (
          DeskGlyph.working,
          DeskStatusInk.working
        ),
      'done' || 'completed' => (DeskGlyph.done, DeskStatusInk.done),
      'cancelled' || 'canceled' => (DeskGlyph.cancelled, DeskStatusInk.quiet),
      _ => (DeskGlyph.todo, DeskStatusInk.quiet),
    };

/// One quiet line for a task in a chat: a tiny status mark, the status in its
/// colour, a dot, and the task's title cut at the edge. Pressing it opens
/// the task.
class TaskStatusLine extends StatefulWidget {
  const TaskStatusLine(
      {super.key, required this.status, required this.title, this.onOpen});
  final String status;
  final String title;
  final VoidCallback? onOpen;

  @override
  State<TaskStatusLine> createState() => _TaskStatusLineState();
}

class _TaskStatusLineState extends State<TaskStatusLine> {
  // The mark starts where the words in the bubble below do.
  static double get _inset => kMobile ? 14 : 12;
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final (glyph, ink) = taskStatusLook(widget.status);
    final status = widget.status.trim();
    final lit = (_hover || _focus) && widget.onOpen != null;
    final size = kMobile ? 14.0 : 13.0;
    final style = sans(size, height: (kMobile ? 20 : 18) / size);
    final line = Row(mainAxisSize: MainAxisSize.min, children: [
      DeskStatusGlyph(glyph,
          key: const ValueKey('task-line-mark'),
          color: ink,
          size: kMobile ? 13 : 12),
      const SizedBox(width: kInlineIconGap),
      if (status.isNotEmpty) ...[
        Text(status,
            key: const ValueKey('task-line-status'),
            style: style.copyWith(color: ink)),
        Text('  \u00b7  ', style: style.copyWith(color: AppColors.fg3)),
      ],
      Flexible(
        child: Text(widget.title,
            key: const ValueKey('task-line-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(
                color: lit ? AppColors.fg1 : AppColors.fg2,
                decoration:
                    lit ? TextDecoration.underline : TextDecoration.none,
                decorationColor: AppColors.fg3)),
      ),
    ]);
    final spoken = [
      'Task',
      if (status.isNotEmpty) status,
      widget.title,
    ].join(', ');
    if (widget.onOpen == null) {
      return Semantics(
          label: spoken,
          excludeSemantics: true,
          child: Padding(padding: EdgeInsets.only(left: _inset), child: line));
    }
    return Semantics(
      button: true,
      label: '$spoken. Open the task',
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onOpen!()),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onOpen,
          child: Container(
            constraints: BoxConstraints(minHeight: kMobile ? 32 : 22),
            // The mark lines up with the words in the bubble below.
            margin: EdgeInsets.only(left: _inset - 2),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            alignment: Alignment.centerLeft,
            decoration: _focus
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.accent, width: 1.5))
                : null,
            child: line,
          ),
        ),
      ),
    );
  }
}

/// An agent's words as its ordinary message in the chat.
Widget agentWords(BuildContext context, DaemonClient? client, String body) {
  if (!kMobile && client != null) {
    return ReaderBubble(
        mine: false,
        name: '',
        child: ChatMessageBody(client: client, body: body, mine: false));
  }
  return ChatBubble(
    mine: false,
    tail: true,
    child: MarkdownBody(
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

/// The title, a link to the task when [onTap] is set.
Widget _shellTitle(String title, VoidCallback? onTap,
    {required TextStyle style}) {
  final text = Text(title, style: style);
  if (onTap == null) return text;
  return CardRowPress(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
      child: Row(children: [
        Expanded(child: text),
        const SizedBox(width: 9),
        AppIcon('chevron-right', size: 14, color: AppColors.fg3),
        const SizedBox(width: 4),
      ]),
    ),
  );
}

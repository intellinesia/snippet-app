part of 'session.dart';

class _QuestionRecord extends StatelessWidget {
  final Map<String, dynamic> event;
  final String? answer;
  final String? agentId;
  final String? agentName;

  /// The face and name lead a run of the agent's messages.
  final bool firstOfRun;

  /// A session's own agent: no face or name.
  final bool bare;
  const _QuestionRecord(this.event,
      {this.answer,
      this.agentId,
      this.agentName,
      this.firstOfRun = true,
      this.bare = false});

  /// Tight: plain text in the same selection as every message, so the
  /// bubble is the height of the others; a text field's line is taller.
  static Widget _selectable(bool tight, String text, {TextStyle? style}) =>
      tight
          ? MessageSelectionArea(child: Text(text, style: style))
          : SelectableText(text, style: style);

  static String _displayAnswer(String s) =>
      s == 'user skipped the question' ? 'Skipped' : s;

  List<Map<String, dynamic>> get _questions {
    final qd = event['questions'];
    final raw = qd is Map ? qd['questions'] : event['questions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Map<String, String> get _answers {
    final out = <String, String>{};
    final src = (answer ?? event['answer'] ?? event['value'] ?? '').toString();
    if (src.trim().isEmpty) return out;
    final qs = _questions;
    if (qs.length <= 1) {
      final text = qs.isEmpty ? '' : (qs.first['text']?.toString() ?? '');
      var body = src.trim();
      if (text.isNotEmpty && body.startsWith(text)) {
        body = body.substring(text.length).trim();
        if (body.startsWith('→')) body = body.substring(1).trim();
      } else if (body.contains('\n→ ')) {
        body = body.split('\n→ ').skip(1).join('\n→ ').trim();
      }
      out[qs.isEmpty ? '0' : qs.first['id']?.toString() ?? '0'] = body;
      return out;
    }
    final parts = src.split(RegExp(r'\n\n+'));
    for (final part in parts) {
      final idx = part.indexOf('\n→ ');
      if (idx < 0) continue;
      final qText = part.substring(0, idx).trim();
      final a = part.substring(idx + 3).trim();
      for (final q in qs) {
        if ((q['text']?.toString() ?? '').trim() == qText) {
          out[q['id']?.toString() ?? qText] = a;
          break;
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final qs = _questions;
    final answers = _answers;
    final rows = <(String, String?)>[
      for (final q in qs)
        (
          q['text']?.toString() ?? '',
          answers[q['id']?.toString() ?? ''] ?? answers['0'],
        ),
      if (qs.isEmpty && event['text'] != null)
        (event['text'].toString(), answers['0']),
    ];
    String shown(String? a) =>
        a == null || a.isEmpty ? 'Not answered' : _displayAnswer(a);
    if (!kMobile) {
      // Once answered, an ask is a conversation like any other: the agent's
      // question as its message, your answer as yours. Nothing else stays.
      final asked = [
        for (final r in rows)
          if (r.$1.trim().isNotEmpty) r.$1.trim(),
      ].join('\n\n');
      final said = [
        for (final r in rows)
          if ((r.$2 ?? '').trim().isNotEmpty)
            rows.length > 1
                ? '${r.$1.trim()}\n→ ${shown(r.$2)}'
                : shown(r.$2),
      ].join('\n\n');
      final name = (agentName ?? '').trim().isEmpty ? 'Snippet' : agentName!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (asked.isNotEmpty)
            ReaderBubble(
              mine: false,
              name: name,
              firstOfRun: firstOfRun,
              bare: bare,
              faceId: agentId ?? 'snippet',
              child: _selectable(kTightChat, asked,
                  // The same size and weight as every message.
                  style: kTightChat
                      ? readerBody(bubble: true)
                      : sans(14, height: 21 / 14, color: AppColors.fg1)),
            ),
          if (said.isNotEmpty) ...[
            const SizedBox(height: kBubbleTurnGap),
            ReaderBubble(
              mine: true,
              name: 'You',
              child: _selectable(kTightChat, said,
                  style: kTightChat
                      ? readerBody(bubble: true)
                      : sans(14, height: 21 / 14, color: AppColors.fg1)),
            ),
          ],
        ],
      );
    }
    if (rows.length <= 1) {
      final (q, a) = rows.isEmpty ? ('Question', null) : rows.first;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s4),
        child: ChatCardResolved(
            title: q.isEmpty ? 'Question' : q,
            subtitle: shown(a),
            approved: answers.isNotEmpty),
      );
    }
    final p = ChatCard.pad;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s4),
      child: ChatCard(dimmed: true, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const ChatCardDivider(),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: p, vertical: S.of(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rows[i].$1,
                    style: sans(kMobile ? 15 : 13,
                        weight: W.strong, color: AppColors.fg2)),
                SizedBox(height: S.s2),
                Text(shown(rows[i].$2),
                    style: sans(13,
                        height: 1.4,
                        color: rows[i].$2 == null || rows[i].$2!.isEmpty
                            ? AppColors.fg3
                            : AppColors.fg3)),
              ],
            ),
          ),
        ],
      ]),
    );
  }
}

/// The approval still waiting for the user, or null. A call an allow-rule covers
/// can run beside it, so neither its automatic decision nor its result settles it.
Map<String, dynamic>? pendingApprovalRequest(
    List<Map<String, dynamic>> events) {
  for (final e in events.reversed) {
    if (e['kind'] == 'approval_request') return e;
    if (e['kind'] == 'decision' &&
        e['request'] == 'approval' &&
        e['via'] != 'rule') {
      return null;
    }
  }
  return null;
}

/// Tells one approval from the next. An older service sends no id.
String approvalKey(Map<String, dynamic> request) =>
    '${request['request_id'] ?? '${request['at']}|${request['index']}|${request['summary']}'}';

class ApprovalBar extends StatefulWidget {
  final List<Map<String, dynamic>> events;
  final void Function(Map<String, dynamic>) onSend;
  final bool showApproveAll;

  /// The asking agent, for the phone's "{Agent} asks" row; the row is left out
  /// when the session's agent is not known yet.
  final String? agentId;
  final String? agentName;
  final String? stepLabel;

  /// Desktop only. The kind of an answer to this request that never arrived,
  /// and whether the connection is down.
  final String? failed;
  final bool offline;

  /// This chat's key in [DeskSeam].
  final String? deskKey;
  final String? sessionId;

  /// Desktop: drawn as the last row of the steps it holds up.
  final bool inStep;
  const ApprovalBar(
      {super.key,
      required this.events,
      required this.onSend,
      this.showApproveAll = false,
      this.agentId,
      this.agentName,
      this.stepLabel,
      this.failed,
      this.offline = false,
      this.deskKey,
      this.sessionId,
      this.inStep = false});
  @override
  State<ApprovalBar> createState() => ApprovalBarState();
}

class ApprovalBarState extends State<ApprovalBar> {
  bool _sent = false;

  final _card = FocusNode(debugLabel: 'approval', skipTraversal: true);
  Map<String, dynamic>? _asked;
  ApprovalWords? _words;

  /// The request on show when a newer one took its place. It stays for a
  /// moment, so a press meant for it cannot answer the new one.
  ApprovalWords? _replaced;
  Timer? _replacedFor;

  @override
  void initState() {
    super.initState();
    _asked = _request;
    if (kMobile) return;
    ApprovalAnswers.instance.addListener(_onAnswers);
    DeskSeam.instance.approvalFocus.addListener(_takeFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
  }

  @override
  void didUpdateWidget(ApprovalBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (kMobile) return;
    if (widget.failed != null && oldWidget.failed == null) _sent = false;
    final was = _asked, now = _request;
    _asked = now;
    if (was == null || now == null || approvalKey(was) == approvalKey(now)) {
      return;
    }
    _sent = false;
    // The next request never opens with one of its buttons ready to press.
    if (_card.hasFocus) _card.requestFocus();
    if (_answered(was)) return;
    _replaced = _words;
    _replacedFor?.cancel();
    _replacedFor = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _replaced = null);
    });
  }

  /// True as well when [request] is no longer in the log to check.
  bool _answered(Map<String, dynamic> request) {
    final events = widget.events;
    final i = events.lastIndexWhere((e) =>
        e['kind'] == 'approval_request' &&
        approvalKey(e) == approvalKey(request));
    return i < 0 ||
        events.skip(i + 1).any((e) =>
            e['kind'] == 'decision' &&
            e['request'] == 'approval' &&
            e['via'] != 'rule');
  }

  void _onAnswers() {
    if (mounted) setState(() {});
  }

  void _takeFocus() {
    final key = widget.deskKey;
    if (!mounted || key == null) return;
    if (!DeskSeam.instance.takeApprovalFocus(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _card.requestFocus();
      movingByKeyboard.value = true;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    ApprovalAnswers.instance.removeListener(_onAnswers);
    DeskSeam.instance.approvalFocus.removeListener(_takeFocus);
    _replacedFor?.cancel();
    _card.dispose();
    super.dispose();
  }

  void _decide(Map<String, dynamic> m) {
    if (_sent) return;
    if (!kMobile && _card.hasFocus) _card.requestFocus();
    setState(() => _sent = true);
    final id = _request?['request_id'];
    widget.onSend({...m, if (id is String) 'request_id': id});
  }

  Map<String, dynamic>? get _request => pendingApprovalRequest(widget.events);

  Widget _askRow(Map<String, dynamic>? req) {
    final raw = req?['at'] ?? req?['created_at'];
    final at = raw is num ? raw.toInt() : 0;
    final mins = at <= 0
        ? 0
        : DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(
                (at > 100000000000 ? at : at * 1000)))
            .inMinutes;
    final name = (widget.agentName ?? '').trim().isEmpty
        ? widget.agentId!
        : widget.agentName!;
    final step = widget.stepLabel;
    final faces = ChatFaces.of(context);
    return Row(children: [
      if (faces) ...[
        AgentMochi(widget.agentId!, size: 20),
        SizedBox(width: S.s8),
      ],
      Expanded(
        child: Text(step == null ? '$name asks' : '$name asks · $step',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(13, weight: W.label, color: AppColors.fg2)),
      ),
      if (mins >= 1) ...[
        SizedBox(width: S.s8),
        Text('waiting $mins min', style: sans(12, color: AppColors.fg3)),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final req = _request;
    final tool = req?['tool_name']?.toString() ?? '';
    var detail = (req?['summary']?.toString() ?? '').trim();
    if (detail.isEmpty) detail = toolArgSummary(tool, req?['arguments']);
    final fullCommand = req == null
        ? null
        : fullApprovalCommand(widget.events, req, detail);
    final parsed = ApprovalSummary.parse(detail, fullCommand: fullCommand);
    final call = req == null ? -1 : widget.events.indexOf(req) - 1;
    final callArgs = call >= 0 ? widget.events[call]['arguments'] : null;
    final callLabel = parsed.lane == null &&
            parsed.customTool == null &&
            fullCommand != null &&
            callArgs is Map
        ? '${callArgs['label'] ?? ''}'.trim()
        : '';
    detail = parsed.shownCommand;
    final laneName = parsed.lane;
    final secrets = parsed.secrets;
    final customTool = parsed.customTool;
    final isVault = secrets.isNotEmpty;
    final index = (req?['index'] as num?)?.toInt() ?? 1;
    final total = (req?['total'] as num?)?.toInt() ?? 1;
    final action = customTool != null
        ? (parsed.newCustomTool
            ? 'Run new custom tool $customTool?'
            : 'Run custom tool $customTool?')
        : switch (tool) {
            'bash' => 'Run this command?',
            'change_files' => 'Make these file changes?',
            '' => 'Allow this action?',
            _ => 'Allow ${toolTitle(tool).toLowerCase()}?',
          };
    final title = approvalTitle(req?['title']);
    final headline = title ?? (callLabel.isNotEmpty ? callLabel : action);
    final reason = '${req?['reason'] ?? ''}'.trim();
    final ruleLabel = isVault ? null : approvalRuleLabel(req?['rule']);
    final isShell = tool == 'bash' || customTool != null;

    // Vault exceptions are configured per secret, never on a review prompt.
    final canAlways = ruleLabel == null &&
        widget.showApproveAll &&
        !isVault &&
        laneName == null &&
        !parsed.newCustomTool;
    final isKnownTool = tool == 'bash' || tool == 'change_files';
    final subtitle = laneName != null
        ? 'Lane «$laneName»'
        : customTool != null
            ? 'Custom tool'
            : tool.isEmpty ||
                    ((callLabel.isEmpty || title != null) && isKnownTool)
                ? null
                : toolTitle(tool);

    if (!kMobile) {
      final alwaysLabel = ruleLabel != null
          ? 'Always allow $ruleLabel'
          : (canAlways ? 'Always allow' : null);
      final at = (req?['at'] ?? req?['created_at']);
      final seconds = at is num ? at.toInt() : 0;
      final words = (
        title: title == null ? headline : '${req!['title']}'.trim(),
        reason: [
          if (reason.isNotEmpty) reason,
          if (subtitle != null) subtitle,
        ].join('\n'),
        command: detail,
        secrets: secrets,
        count: total > 1 ? '$index of $total' : null,
        at: seconds > 100000000000 ? seconds ~/ 1000 : seconds,
      );
      final replaced = _replaced;
      if (replaced != null) {
        return ApprovalCard(words: replaced, inStep: widget.inStep);
      }
      _words = words;
      final shared =
          ApprovalAnswers.instance.of(widget.sessionId, req?['request_id']);
      final lost = shared?.failed ?? false ? shared!.kind : widget.failed;
      return ApprovalCard(
        inStep: widget.inStep,
        words: words,
        focusNode: _card,
        footer: ApprovalFooter(
          icons: true,
          inkPrimary: true,
          start: true,
          approveLabel: 'Approve',
          state: ApprovalSend.of(shared?.failed ?? false ? null : shared,
              busy: _sent, failed: lost, offline: widget.offline),
          left: alwaysLabel == null
              ? null
              : ApprovalAlways(alwaysLabel,
                  onTap: () => _decide({
                        'kind':
                            ruleLabel != null ? 'approve_rule' : 'approve_all'
                      })),
          onDecide: (ok) => _decide(ok
              ? {
                  // Retry sends what was first pressed.
                  'kind': switch (lost) {
                    null || 'deny' => 'approve',
                    final kind => kind,
                  }
                }
              : {'kind': 'deny'}),
        ),
      );
    }

    // Phone: the ask as one compact row, as on desktop: what it is for on
    // one line, the command, then Approve and Deny.
    if (kMobile && !isVault) {
      final always = ruleLabel != null || canAlways
          ? () => _decide(
              {'kind': ruleLabel != null ? 'approve_rule' : 'approve_all'})
          : null;
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 2, 0, 6),
        child: PhoneAskRow(
          say: title ?? (reason.isNotEmpty ? reason.split('\n').first : headline),
          note: title != null && reason.isNotEmpty ? reason : null,
          command: detail,
          count: total > 1 ? '$index of $total' : null,
          busy: _sent,
          onApprove: () => _decide({'kind': 'approve'}),
          onDeny: () => _decide({'kind': 'deny'}),
          onAlways: always,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s6),
      child: ChatCard(children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (kMobile) const NeedsYouRow(),
                ChatCardHeader(
                  title: headline,
                  subtitle: reason.isEmpty ? subtitle : null,
                  subtitleView: reason.isEmpty
                      ? null
                      : ApprovalReason(reason, meta: subtitle),
                  eyebrow:
                      kMobile && widget.agentId != null ? _askRow(req) : null,
                  trailing: total > 1 ? ChatCardPill('$index of $total') : null,
                  padBottom: detail.isNotEmpty || isVault,
                ),
                // Exact 16pt gap between title and actions when there is no body.
                if (detail.isEmpty && !isVault) const SizedBox(height: 16),
                if (detail.isNotEmpty)
                  ChatCardBody(
                    child: Container(
                      padding:
                          EdgeInsets.fromLTRB(S.s12, S.of(10), S.s12, S.s6),
                      decoration: BoxDecoration(
                        color: AppColors.surface3,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ApprovalCode(code: detail, shell: isShell),
                    ),
                  ),
                if (isVault)
                  ChatCardBody(
                    child: Wrap(spacing: S.s6, runSpacing: S.s4, children: [
                      for (final name in secrets)
                        Tag(name, tone: Tone.run, icon: 'key', mono: true),
                    ]),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding:
              EdgeInsets.fromLTRB(ChatCard.pad, 0, ChatCard.pad, ChatCard.pad),
          child: ApprovalDecideButtons(
            busy: _sent,
            onAllowOnce: () => _decide({'kind': 'approve'}),
            onDeny: () => _decide({'kind': 'deny'}),
            onAlways: ruleLabel != null || canAlways
                ? () => _decide({
                      'kind': ruleLabel != null ? 'approve_rule' : 'approve_all'
                    })
                : null,
          ),
        ),
      ]),
    );
  }
}

/// The agent's plan as a compact checklist: done steps recede, the step in
/// progress is highlighted, and the optional explanation says why it changed.
class QuestionBar extends StatefulWidget {
  final Map<String, dynamic> question;
  final void Function(Map<String, dynamic>) onSend;

  /// The asking agent, for the desktop card's "{Agent} asks" line.
  final String? agentName;

  /// Whether this transcript is the keyboard-active desktop surface.
  final bool active;
  const QuestionBar(
      {super.key,
      required this.question,
      required this.onSend,
      this.agentName,
      this.agentId,
      this.failed = false,
      this.active = true,
      this.ownAnswerInComposer = false});

  /// The message box stays and takes your own answer, so the question
  /// doesn't offer a box of its own.
  final bool ownAnswerInComposer;

  /// The last answer never arrived; it stays filled in to send again.
  final bool failed;

  /// The asking agent's id, for the phone card's face.
  final String? agentId;
  @override
  State<QuestionBar> createState() => QuestionBarState();
}

/// One question with answers to tap, which the desktop's tight grid shows in
/// the approval's form: your own answer can go in the message box.
bool questionTakesComposer(Map<String, dynamic> question) {
  final qs = question['questions'];
  if (qs is! List || qs.length != 1 || qs.first is! Map) return false;
  final k = (qs.first as Map)['answer_kind'];
  final kind = k is Map ? '${k['kind']}' : 'free_text';
  return kind != 'multi_choice' && kind != 'free_text';
}

/// One selectable answer to a question.
class _QOption {
  final String value;
  final String label;
  final String description;
  final bool recommended;
  const _QOption(this.value, this.label,
      {this.description = '', this.recommended = false});

  /// How the choice reads in the answer: the label, with the value alongside
  /// when it says something the label doesn't ("android" for "Android" adds
  /// nothing).
  String get answer {
    String norm(String x) =>
        x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return norm(value) == norm(label) ? label : '$label ($value)';
  }
}

class QuestionBarState extends State<QuestionBar> {
  final Map<String, TextEditingController> _text = {};
  final Map<String, String> _choice = {};
  final Map<String, Set<String>> _multi = {};
  final Set<String> _skipped = {};
  final Set<String> _freeText = {};
  final FocusNode _keys = FocusNode(debugLabel: 'question keys');
  bool _sent = false;
  bool _review = false;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    // The recommended option starts selected (ticked, for multi-choice).
    for (final q in _questions) {
      final id = q['id'].toString();
      final rec = _options(q).where((o) => o.recommended).map((o) => o.value);
      if (_kind(q) == 'multi_choice') {
        _multi[id] = rec.toSet();
      } else if (_kind(q) == 'single_choice' && rec.isNotEmpty) {
        _choice[id] = rec.first;
      }
    }
    if (!kMobile && widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _keys.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant QuestionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.failed && !oldWidget.failed) _sent = false;
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _keys.requestFocus();
      });
    } else {
      _keys.unfocus();
    }
  }

  TextEditingController _controllerFor(String id) {
    return _text.putIfAbsent(id, () {
      final c = TextEditingController();
      c.addListener(_onAnswerChanged);
      return c;
    });
  }

  void _onAnswerChanged() {
    if (mounted) setState(() {});
  }

  Map<String, dynamic>? get _currentQuestion => _questions.isEmpty
      ? null
      : _questions[_step.clamp(0, _questions.length - 1)];

  List<Map<String, dynamic>> get _questions =>
      ((widget.question['questions'] as List?) ?? const [])
          .cast<Map<String, dynamic>>();

  String _kind(Map<String, dynamic> q) =>
      (q['answer_kind'] is Map ? q['answer_kind']['kind'] : null)?.toString() ??
      'free_text';

  String _header(Map<String, dynamic> q, int i) {
    final h = '${q['header'] ?? ''}'.trim();
    return h.isEmpty ? 'Q${i + 1}' : h;
  }

  /// Options for a choice question, the recommended one first.
  List<_QOption> _options(Map<String, dynamic> q) {
    final ak = q['answer_kind'] is Map ? q['answer_kind'] as Map : const {};
    String labelOr(String k, String fallback) {
      final v = '${ak[k] ?? ''}'.trim();
      return v.isEmpty ? fallback : v;
    }

    switch (_kind(q)) {
      case 'yes_no':
        return const [_QOption('yes', 'Yes'), _QOption('no', 'No')];
      case 'confirm':
        return [
          _QOption('confirm', labelOr('confirm_label', 'Confirm')),
          _QOption('cancel', labelOr('cancel_label', 'Cancel')),
        ];
      case 'single_choice':
      case 'multi_choice':
        final opts = [
          for (final e
              in ((ak['choices'] as List?) ?? const []).whereType<Map>())
            _QOption('${e['value']}'.trim(), '${e['label']}'.trim(),
                description: '${e['description'] ?? ''}'.trim(),
                recommended: e['recommended'] == true),
        ];
        // Stable: recommended first, the rest in the agent's order.
        return [
          ...opts.where((o) => o.recommended),
          ...opts.where((o) => !o.recommended),
        ];
    }
    return const [];
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    _keys.dispose();
    super.dispose();
  }

  bool _answered(Map<String, dynamic> q) {
    final id = q['id'].toString();
    if (_skipped.contains(id)) return true;
    final k = _kind(q);
    if (k == 'free_text' || _freeText.contains(id)) {
      return _text[id]?.text.trim().isNotEmpty ?? false;
    }
    if (k == 'multi_choice') return _multi[id]?.isNotEmpty ?? false;
    return _choice[id]?.isNotEmpty ?? false;
  }

  bool get _ready {
    if (_review) return true;
    final q = _currentQuestion;
    return q != null && _answered(q);
  }

  String _answerFor(Map<String, dynamic> q) {
    final id = q['id'].toString();
    if (_skipped.contains(id)) return 'user skipped the question';
    final k = _kind(q);
    if (k == 'free_text' || _freeText.contains(id)) {
      return _text[id]?.text.trim() ?? '';
    }
    final opts = _options(q);
    if (k == 'multi_choice') {
      final picked = _multi[id] ?? const {};
      return opts
          .where((o) => picked.contains(o.value))
          .map((o) => o.answer)
          .join(', ');
    }
    return opts.where((o) => o.value == _choice[id]).firstOrNull?.answer ?? '';
  }

  /// Next question, the review once all are answered, then send.
  void _submit() {
    if (_questions.isEmpty || !_ready || _sent) return;
    if (!_review && _step < _questions.length - 1) {
      setState(() => _step++);
      return;
    }
    if (!_review && _questions.length > 1) {
      setState(() => _review = true);
      return;
    }
    setState(() => _sent = true);
    final parts =
        _questions.map((q) => '${q['text']}\n→ ${_answerFor(q)}').toList();
    widget.onSend({'kind': 'answer', 'value': parts.join('\n\n')});
  }

  void _back() {
    if (_sent) return;
    setState(() {
      if (_review) {
        _review = false;
      } else if (_step > 0) {
        _step--;
      }
    });
  }

  /// Jump to a question from its tab or the review.
  void _goTo(int i) {
    if (_sent) return;
    setState(() {
      _review = false;
      _step = i.clamp(0, _questions.length - 1);
    });
  }

  void _skip() {
    final q = _currentQuestion;
    if (q == null || _sent) return;
    final id = q['id'].toString();
    _skipped.add(id);
    _freeText.remove(id);
    _choice.remove(id);
    _multi.remove(id);
    _submit();
  }

  void _pick(Map<String, dynamic> q, _QOption o) {
    final id = q['id'].toString();
    setState(() {
      _skipped.remove(id);
      _freeText.remove(id);
      if (_kind(q) == 'multi_choice') {
        final set = _multi.putIfAbsent(id, () => <String>{});
        set.contains(o.value) ? set.remove(o.value) : set.add(o.value);
      } else {
        _choice[id] = o.value;
      }
    });
  }

  void _toggleFreeText() {
    final q = _currentQuestion;
    if (q == null || _sent) return;
    final id = q['id'].toString();
    setState(() {
      _skipped.remove(id);
      _freeText.contains(id) ? _freeText.remove(id) : _freeText.add(id);
    });
  }

  /// Desktop keys: 1-9 pick (toggle for multi-choice), Enter moves on.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (!widget.active || e is! KeyDownEvent || _sent) {
      return KeyEventResult.ignored;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    final q = _currentQuestion;
    final ch = e.character;
    if (q == null || _review || ch == null) return KeyEventResult.ignored;
    final n = int.tryParse(ch);
    final opts = _options(q);
    if (!deskTypingFocused() &&
        n != null &&
        n >= 1 &&
        n <= opts.length &&
        n <= 9) {
      _pick(q, opts[n - 1]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _numberHint(int index) =>
      Text('${index + 1}', style: mono(10, color: AppColors.fg3));

  List<Widget> _inputFor(Map<String, dynamic> q) {
    final id = q['id'].toString();
    final k = _kind(q);
    final opts = _options(q);
    final controller = _controllerFor(id);
    final multi = k == 'multi_choice';
    final writing = k == 'free_text' || _freeText.contains(id);
    return [
      if (k != 'free_text') ...[
        const ChatCardDivider(),
        for (var i = 0; i < opts.length; i++) ...[
          ChatCardOption(
            label: opts[i].label,
            detail: opts[i].description,
            multi: multi,
            recommended: opts[i].recommended,
            selected: multi
                ? (_multi[id]?.contains(opts[i].value) ?? false) &&
                    !_freeText.contains(id)
                : _choice[id] == opts[i].value && !_freeText.contains(id),
            trailing: !kMobile && i < 9 ? _numberHint(i) : null,
            onTap: _sent ? null : () => _pick(q, opts[i]),
          ),
          const ChatCardDivider(),
        ],
        ChatCardOption(
          label: _freeText.contains(id)
              ? 'Writing a response'
              : 'Write your own answer',
          muted: !_freeText.contains(id),
          multi: multi,
          selected: _freeText.contains(id),
          onTap: _sent ? null : _toggleFreeText,
        ),
      ],
      if (writing)
        Padding(
          padding: EdgeInsets.fromLTRB(ChatCard.pad,
              k == 'free_text' ? 0 : S.of(10), ChatCard.pad, S.s4),
          child: AppField(
              controller: controller,
              hint: 'Write your answer',
              minLines: 2,
              maxLines: 4,
              onSubmitted: (_) => _submit()),
        ),
    ];
  }

  List<Widget> _reviewRows() => [
        const ChatCardDivider(),
        for (var i = 0; i < _questions.length; i++) ...[
          if (i > 0) const ChatCardDivider(),
          InkWell(
            onTap: _sent ? null : () => _goTo(i),
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: ChatCard.pad, vertical: S.of(10)),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_header(_questions[i], i), style: TS.meta()),
                      SizedBox(height: S.s2),
                      Text(_answerFor(_questions[i]),
                          style: sans(kMobile ? 15 : 13,
                              height: 1.4, color: AppColors.fg1)),
                    ],
                  ),
                ),
                SizedBox(width: S.s8),
                Text('Edit', style: sans(13, color: AppColors.fg3)),
              ]),
            ),
          ),
        ],
      ];

  /// Tight: the question in the approval's form. A dot on the icon line
  /// with the question beside it, then each answer as a faint panel like the
  /// command an approval shows, its number at the left. A click sends.
  Widget _tightQuestion(Map<String, dynamic> q, String title, String? ctx,
      List<_QOption> opts, bool writing, bool failedNow) {
    final id = q['id']?.toString() ?? '';
    return Semantics(
      container: true,
      label: 'Needs your answer',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.only(left: TranscriptGrid.of(context).iconLeft),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
              const SizedBox(width: kInlineIconGap),
              Expanded(
                child: Text(_sent ? 'Sending your answer' : title,
                    style: sans(12, height: 18 / 12, color: AppColors.fg1)),
              ),
            ]),
          ),
          if (ctx != null && ctx.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 2, left: TranscriptGrid.of(context).afterIcon),
              child: Text(ctx,
                  style: sans(12, height: 18 / 12, color: AppColors.fg3)),
            ),
          const SizedBox(height: 4),
          for (var i = 0; i < opts.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Padding(
              padding: EdgeInsets.only(left: TranscriptGrid.of(context).afterIcon),
              child: _TightChoice(
                number: i < 9 ? '${i + 1}' : null,
                label: opts[i].label,
                description: opts[i].description,
                recommended: opts[i].recommended,
                selected: _choice[id] == opts[i].value && !writing,
                disabled: _sent,
                onTap: () {
                  _pick(q, opts[i]);
                  _submit();
                },
              ),
            ),
          ],
          if (!widget.ownAnswerInComposer || writing) ...[
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsets.only(left: TranscriptGrid.of(context).afterIcon),
            child: writing
                ? Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: AskTextInput(
                        controller: _controllerFor(id),
                        enabled: !_sent,
                        onSubmitted: (_) => _submit(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AskButton('Send',
                        variant: AskButtonVariant.primary,
                        busy: _sent,
                        shortcut: '↵',
                        onTap: (_ready && !_sent) ? _submit : null),
                  ])
                : _TightChoice(
                    label: 'Type your own answer',
                    quiet: true,
                    selected: false,
                    disabled: _sent,
                    onTap: _toggleFreeText,
                  ),
          ),
          ],
          if (failedNow)
            Padding(
              padding: EdgeInsets.only(top: 6, left: TranscriptGrid.of(context).afterIcon),
              child: Row(children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text("Couldn't send your answer. It is still here.",
                        style: sans(12, height: 18 / 12, color: AppColors.fg1)),
                  ),
                ),
                AskButton('Retry',
                    variant: AskButtonVariant.primary,
                    onTap: _ready ? _submit : null),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _deskCard({
    required Map<String, dynamic>? q,
    required String? ctx,
    required int total,
    required bool last,
    required String nextLabel,
  }) {
    final name = (widget.agentName ?? '').trim();
    final title =
        _review ? 'Check your answers' : q?['text']?.toString() ?? 'Question';
    final kindLabel = _review
        ? 'Review answers'
        : total > 1
            ? 'Question · ${_step + 1} of $total'
            : 'Question';
    final meta = name;

    Widget reviewRows() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _questions.length; i++) ...[
              if (i > 0) const SizedBox(height: 5),
              Material(
                color: AppColors.surface2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                  side: BorderSide(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _sent ? null : () => _goTo(i),
                  borderRadius: BorderRadius.circular(7),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_header(_questions[i], i),
                                style: sans(11,
                                    height: 15 / 11, color: AppColors.fg3)),
                            Text(_answerFor(_questions[i]),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: sans(12.5,
                                    height: 17 / 12.5, color: AppColors.fg1)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('Edit',
                          style: sans(11.5,
                              height: 15 / 11.5,
                              weight: FontWeight.w500,
                              color: AppColors.fg3)),
                    ]),
                  ),
                ),
              ),
            ],
          ],
        );

    Widget? footerLeft;
    Widget questionInput() {
      final id = q?['id']?.toString();
      if (q == null || id == null) return const SizedBox.shrink();
      final kind = _kind(q);
      final opts = _options(q);
      final writing = kind == 'free_text' || _freeText.contains(id);
      final children = <Widget>[];
      if (ctx != null && ctx.isNotEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(ctx,
              style: sans(12.5, height: 18 / 12.5, color: AppColors.fg3)),
        ));
      }
      if (kind == 'multi_choice') {
        final picked = _multi[id] ?? const <String>{};
        footerLeft = Text('${picked.length} of ${opts.length} selected',
            style: sans(11.5, height: 16 / 11.5, color: AppColors.fg3));
        children.add(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final o in opts)
              AskCheckboxRow(
                label: o.label,
                description: o.description,
                selected: picked.contains(o.value),
                onTap: _sent ? null : () => _pick(q, o),
              ),
          ],
        ));
      } else if (kind != 'free_text') {
        children.add(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < opts.length; i++) ...[
              if (i > 0) const SizedBox(height: 5),
              AskChoiceRow(
                label: opts[i].label,
                description: opts[i].description,
                keyHint: i < 9 ? '${i + 1}' : null,
                recommended: opts[i].recommended,
                selected:
                    _choice[id] == opts[i].value && !_freeText.contains(id),
                disabled: _sent,
                onTap: () => _pick(q, opts[i]),
              ),
            ],
            const SizedBox(height: 5),
            AskChoiceRow(
              label: _freeText.contains(id)
                  ? 'Writing a response'
                  : 'Write your own answer…',
              keyHint: opts.length < 9 ? '${opts.length + 1}' : null,
              custom: true,
              selected: _freeText.contains(id),
              disabled: _sent,
              onTap: _toggleFreeText,
            ),
          ],
        ));
      }
      if (writing) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AskTextInput(
            controller: _controllerFor(id),
            enabled: !_sent,
            onSubmitted: (_) => _submit(),
          ),
        ));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      );
    }

    // One question with answers to tap: the agent's question as its message,
    // a line that it waits on you, and the answers. A tap sends; no card.
    final plain = !_review &&
        total == 1 &&
        q != null &&
        _kind(q) != 'multi_choice' &&
        _kind(q) != 'free_text';
    if (plain) {
      final id = q['id']?.toString() ?? '';
      final opts = _options(q);
      final writing = _freeText.contains(id);
      final failedNow = widget.failed && !_sent;
      if (kTightChat) {
        return _tightQuestion(q, title, ctx, opts, writing, failedNow);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: EdgeInsets.only(left: TranscriptGrid.of(context).bubbleLeft),
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            decoration: BoxDecoration(
                color: Desk.agentBubble,
                borderRadius: BorderRadius.circular(18)),
            child: Text(title,
                style: sans(13, height: 20 / 13, color: AppColors.fg1)),
          ),
          if (ctx != null && ctx.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 4, left: TranscriptGrid.of(context).text),
              child: Text(ctx,
                  style: sans(12.5, height: 18 / 12.5, color: AppColors.fg3)),
            ),
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsets.only(left: TranscriptGrid.of(context).iconLeft),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 16,
                height: 16,
                child: Center(
                  child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                          color: Desk.needsLabel, shape: BoxShape.circle)),
                ),
              ),
              const SizedBox(width: kInlineIconGap),
              Text(_sent ? 'Sending your answer' : 'Waiting for your answer',
                  style: sans(12, height: 16 / 12, color: Desk.needsLabel)),
            ]),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < opts.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Padding(padding: EdgeInsets.only(left: TranscriptGrid.of(context).text), child: AskChoiceRow(
              label: opts[i].label,
              description: opts[i].description,
              keyHint: i < 9 ? '${i + 1}' : null,
              recommended: opts[i].recommended,
              selected: _choice[id] == opts[i].value && !writing,
              disabled: _sent,
              onTap: () {
                _pick(q, opts[i]);
                _submit();
              },
            )),
          ],
          const SizedBox(height: 4),
          Padding(padding: EdgeInsets.only(left: TranscriptGrid.of(context).text), child: AskChoiceRow(
            label: writing ? 'Writing your own answer' : 'Or type your own answer',
            custom: true,
            selected: writing,
            disabled: _sent,
            onTap: _toggleFreeText,
          )),
          if (writing)
            Padding(
              padding: EdgeInsets.only(top: 8, left: TranscriptGrid.of(context).text),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: AskTextInput(
                    controller: _controllerFor(id),
                    enabled: !_sent,
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                const SizedBox(width: 8),
                AskButton('Send',
                    variant: AskButtonVariant.primary,
                    busy: _sent,
                    shortcut: '↵',
                    onTap: (_ready && !_sent) ? _submit : null),
              ]),
            ),
          if (failedNow)
            Padding(
              padding: EdgeInsets.only(top: 8, left: TranscriptGrid.of(context).text),
              child: Row(children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text("Couldn't send your answer. It is still here.",
                        style: sans(13, height: 20 / 13, color: AppColors.fg1)),
                  ),
                ),
                AskButton('Retry',
                    variant: AskButtonVariant.primary,
                    onTap: _ready ? _submit : null),
              ]),
            ),
        ],
      );
    }
    final input = _review ? reviewRows() : questionInput();
    final failed = widget.failed && !_sent;
    final body = !failed
        ? input
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              input,
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text("Couldn't send your answer. It is still here.",
                      style: sans(13, height: 20 / 13, color: AppColors.fg1)),
                ),
              ),
            ],
          );
    return DesktopAskCard(
      kindLabel: kindLabel,
      title: title,
      meta: meta,
      payload: body,
      footerLeft: footerLeft,
      actions: [
        if (!_review)
          AskButton('Skip',
              variant: AskButtonVariant.ghost, onTap: _sent ? null : _skip),
        if (_step > 0 || _review)
          AskButton('Back',
              variant: AskButtonVariant.secondary, onTap: _sent ? null : _back),
        AskButton(failed && last ? 'Retry' : nextLabel,
            variant: AskButtonVariant.primary,
            busy: _sent,
            shortcut: '↵',
            onTap: (_ready && !_sent) ? _submit : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctx = widget.question['context']?.toString();
    final total = _questions.length;
    final last = _review || total <= 1;
    final nextLabel = _review || total <= 1
        ? 'Send'
        : _step < total - 1
            ? 'Next'
            : 'Review';
    final q = _currentQuestion;
    final hasCtx = ctx != null && ctx.isNotEmpty && ctx != 'null' && _step == 0;
    final steps = total > 1
        ? (_review
            ? Text('Review', style: sans(13, color: AppColors.fg3))
            : ChatCardSteps(index: _step, total: total))
        : null;
    final who = kMobile
        ? ChatCardWho(
            agentId: widget.agentId ?? 'snippet',
            name: (widget.agentName ?? '').trim().isEmpty
                ? 'Agent'
                : widget.agentName!.trim())
        : null;
    final eyebrow = who == null
        ? steps
        : steps == null
            ? who
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [who, const SizedBox(height: 8), steps]);
    if (!kMobile) {
      return Focus(
        focusNode: _keys,
        onKeyEvent: _onKey,
        child: _deskCard(
            q: q,
            ctx: hasCtx ? ctx : null,
            total: total,
            last: last,
            nextLabel: nextLabel),
      );
    }
    // Board ask: a two-way question is prose plus two pills, one tap.
    final pair = !_review &&
            total == 1 &&
            q != null &&
            _kind(q) != 'multi_choice' &&
            !_freeText.contains(q['id'].toString())
        ? _options(q)
        : const <_QOption>[];
    if (pair.length == 2) {
      final primary =
          pair.firstWhere((o) => o.recommended, orElse: () => pair.first);
      final secondary = pair.firstWhere((o) => !identical(o, primary));
      void answer(_QOption o) {
        _pick(q!, o);
        _submit();
      }

      return Padding(
        padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s6),
        child: ChatCard(children: [
          ChatCardHeader(
            title: q!['text']?.toString() ?? '',
            subtitle: hasCtx ? ctx : null,
            eyebrow: eyebrow,
          ),
          const SizedBox(height: 2),
          ChatCardActions(
            link: 'Write your own answer',
            onLink: _sent ? null : _toggleFreeText,
            buttons: [
              ChatCardButton(secondary.label,
                  kind: ChatCardButtonKind.secondary,
                  onTap: _sent ? null : () => answer(secondary)),
              ChatCardButton(primary.label,
                  busy: _sent, onTap: _sent ? null : () => answer(primary)),
            ],
          ),
        ]),
      );
    }
    return Focus(
      focusNode: _keys,
      onKeyEvent: _onKey,
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s6),
        child: ChatCard(children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_review) ...[
                    ChatCardHeader(
                        title: 'Check your answers', eyebrow: eyebrow),
                    ..._reviewRows(),
                  ] else if (q != null) ...[
                    ChatCardHeader(
                      title: q['text']?.toString() ?? '',
                      subtitle: hasCtx ? ctx : null,
                      eyebrow: eyebrow,
                    ),
                    ..._inputFor(q),
                  ],
                ],
              ),
            ),
          ),
          if (!kMobile && !_sent)
            Padding(
              padding: EdgeInsets.fromLTRB(ChatCard.pad, S.s8, ChatCard.pad, 0),
              child: Text(last ? 'Enter to submit' : 'Enter for next',
                  style: TS.caption(AppColors.fg3)),
            ),
          SizedBox(height: S.of(10)),
          ChatCardActions(
            stack: !(_step > 0 || _review),
            buttons: [
              if (_step > 0 || _review)
                ChatCardButton('Back',
                    kind: ChatCardButtonKind.secondary,
                    onTap: _sent ? null : _back),
              ChatCardButton(nextLabel,
                  busy: _sent, onTap: (_ready && !_sent) ? _submit : null),
            ],
            link: _review ? null : 'Skip',
            onLink: _sent ? null : _skip,
          ),
        ]),
      ),
    );
  }
}

class _Attachment {
  final String name;
  final bool isImage;
  final bool isAudio;
  final bool voiceNote;
  final String? localPath;
  String? remotePath;
  bool uploading = true;

  /// How much of the upload has gone, 0 to 1.
  final progress = ValueNotifier<double>(0);
  bool removed = false;

  /// The upload failed. It keeps its place until Retry succeeds or Remove
  /// gives the place up; [missing] means the local file can no longer retry.
  bool failed = false;
  bool missing = false;

  /// Bytes-only attachments (clipboard images and recordings) keep their data
  /// for previews and in-memory retries; they are not written into drafts.
  Uint8List? bytes;

  /// Set when the upload failed and the local file is still there.
  VoidCallback? retry;

  /// Text pasted into the composer, kept as a card and sent inline.
  String? pastedText;
  _Attachment(
      {required this.name,
      required this.isImage,
      required this.isAudio,
      this.voiceNote = false,
      this.localPath});

  _Attachment.pasted(String text)
      : name = 'Pasted text',
        isImage = false,
        isAudio = false,
        voiceNote = false,
        localPath = null,
        pastedText = text,
        uploading = false;

  /// Brought back from a saved draft. A failed file is retried from its local
  /// path; when that path is gone it can only be removed.
  _Attachment.fromDraft(DraftAttachment d)
      : name = d.name,
        isImage = d.isImage,
        isAudio = d.isAudio,
        voiceNote = d.voiceNote,
        localPath = d.localPath,
        remotePath = d.remotePath,
        pastedText = d.pastedText,
        failed = d.failed,
        missing = d.failed &&
            (d.localPath == null || !File(d.localPath!).existsSync()),
        uploading = false;

  DraftAttachment toDraft() => DraftAttachment(
        name: name,
        isImage: isImage,
        isAudio: isAudio,
        voiceNote: voiceNote,
        failed: failed,
        localPath: localPath,
        remotePath: remotePath,
        pastedText: pastedText,
      );

  bool get ready => remotePath != null || pastedText != null;

  /// Failed clipboard and keyboard images have no path to retry after a
  /// restart, so only path-backed failures belong in a saved draft.
  bool get savedInDraft => ready || (failed && localPath != null);

  /// The uploaded file as an `attachments` entry; null for pasted text.
  MessageAttachment? get file => pastedText != null || remotePath == null
      ? null
      : MessageAttachment.local(remotePath!, name: name, voiceNote: voiceNote);
}

class _SessionActionsPanel extends StatefulWidget {
  final HarnessState? session;
  final VoidCallback onLanes;
  final VoidCallback? onGiveWork;
  final VoidCallback? onAutonomy;
  final VoidCallback? onWakes;
  final bool hideShell;
  final VoidCallback onTerm;
  final VoidCallback onGit;
  final VoidCallback onFiles;
  final VoidCallback onDeliverables;
  final VoidCallback? onPullRequests;
  final VoidCallback onProcesses;
  final VoidCallback onAllWakes;
  final VoidCallback? onTasks;
  final VoidCallback onCompact;
  final VoidCallback onCheckpoints;
  final VoidCallback onMemory;
  final VoidCallback? onFileChanges;
  final int fileChangeCount;
  final bool hideWorkspace;
  final bool hideGoal;
  final bool hideCheckpoints;
  final bool? autoSettle;
  final ValueChanged<bool>? onAutoSettle;

  /// The session's persisted cold-resume mode ('ask'/'lean'/'full'), when the
  /// session is allowed to change it.
  final String? resumeMode;
  final ValueChanged<String>? onResumeMode;

  /// Pass the session to another agent; null hides the row.
  final VoidCallback? onHandOff;
  final VoidCallback? onFork;
  final Widget? header;

  /// The Actions page layout: hero, grouped rows and drill-in pages.
  final bool page;

  /// Deletes the session; null hides the danger group.
  final VoidCallback? onDelete;
  final String? ownAgent;
  final String? ownProfile;

  /// Profile name to provider, for the lane provider icons.
  final Map<String, String> providers;
  const _SessionActionsPanel({
    required this.session,
    this.onFork,
    this.header,
    this.page = false,
    this.onDelete,
    this.ownAgent,
    this.ownProfile,
    this.providers = const {},
    required this.onLanes,
    this.onGiveWork,
    this.onAutonomy,
    this.onWakes,
    this.hideShell = false,
    required this.onTerm,
    required this.onGit,
    required this.onFiles,
    required this.onDeliverables,
    this.onPullRequests,
    required this.onProcesses,
    required this.onAllWakes,
    this.onTasks,
    required this.onCompact,
    required this.onCheckpoints,
    required this.onMemory,
    this.onFileChanges,
    this.fileChangeCount = 0,
    this.hideWorkspace = false,
    this.hideGoal = false,
    this.hideCheckpoints = false,
    this.autoSettle,
    this.onAutoSettle,
    this.resumeMode,
    this.onResumeMode,
    this.onHandOff,
  });

  @override
  State<_SessionActionsPanel> createState() => _SessionActionsPanelState();
}

class _SessionActionsPanelState extends State<_SessionActionsPanel> {
  String? _open;
  ({String title, Widget Function(BuildContext, VoidCallback) body})? _sub;
  late bool? _auto = widget.autoSettle;
  late String? _resume = widget.resumeMode;
  void _toggle(String id) => setState(() => _open = _open == id ? null : id);

  Widget _group(String label, List<Widget> rows) =>
      ActionGroup(label: label, rows: rows, card: true);

  Widget _row({
    required String icon,
    required String label,
    String? detail,
    String? value,
    String? id,
    VoidCallback? onTap,
    Widget? child,
    Widget? trailing,
  }) =>
      ActionRow(
        icon: icon,
        label: label,
        detail: detail,
        value: value,
        dense: true,
        expandable: id != null,
        open: id != null && _open == id,
        onTap: onTap ?? (id != null ? () => _toggle(id) : null),
        trailing: trailing,
        child: child,
      );

  Widget? _autoSettleRow() {
    final on = _auto;
    if (on == null || widget.onAutoSettle == null) return null;
    void flip() {
      setState(() => _auto = !on);
      widget.onAutoSettle!(!on);
    }

    return _row(
      icon: 'archive',
      label: 'Auto-settle',
      detail: 'Save memory and park this chat after 12 hours idle',
      onTap: flip,
      trailing: SettingsSwitch(value: on, onChanged: (_) => flip()),
    );
  }

  Widget? _resumeModeRow() {
    final mode = _resume;
    if (mode == null || widget.onResumeMode == null) return null;
    void pick(String m) {
      setState(() => _resume = m);
      widget.onResumeMode!(m);
    }

    return _row(
      icon: 'clock',
      label: 'Cold resume',
      detail: 'How a cold session picks up its history',
      value: _modeLabel(mode),
      id: 'resume',
      child: Row(children: [
        for (final m in const ['ask', 'lean', 'full'])
          Padding(
            padding: EdgeInsets.only(right: S.s6),
            child: Btn(
              _modeLabel(m),
              small: true,
              variant: m == mode ? BtnVariant.primary : BtnVariant.secondary,
              onTap: () => pick(m),
            ),
          ),
      ]),
    );
  }

  static String _modeLabel(String mode) => switch (mode) {
        'lean' => 'Lean',
        'full' => 'Full',
        _ => 'Ask',
      };

  /// A drill-in: a pushed page on phones (so back steps out one level), the
  /// panel's own content on desktop where a popover has no route stack.
  void _drill(BuildContext context, String title,
      Widget Function(BuildContext, VoidCallback) body) {
    if (kMobile) {
      pushActionsSubPage(context,
          title: title, padded: title != 'Behaviour', body: body);
    } else {
      setState(() => _sub = (title: title, body: body));
    }
  }

  /// Leaves a drill-in page, then runs an action that closes the whole panel.
  void _leave(VoidCallback back, VoidCallback action) {
    if (kMobile) back();
    action();
  }

  SettingsRow _prow(String icon, String label, String? sub, VoidCallback? onTap,
          {String? value, bool accent = false, bool danger = false}) =>
      SettingsRow(
        icon: icon,
        label: label,
        sub: sub,
        value: value,
        accent: accent,
        danger: danger,
        chevron: !danger,
        onTap: onTap,
      );

  Widget _pageBuild(BuildContext context) {
    final s = widget.session;
    final lanes = s?.lanes ?? const <LaneInfo>[];
    final running = lanes.where((l) => l.running).length;
    final counts = s?.counts ?? const SessionCounts();
    final sub = _sub;
    if (sub != null && !kMobile) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
                Grouped.padX, Grouped.padX, Grouped.padX, 8),
            child: Row(children: [
              GroupedCircleButton(
                  icon: 'chevron-left',
                  tooltip: 'Back',
                  onTap: () => setState(() => _sub = null)),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(sub.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Grouped.pageTitleStyle())),
            ]),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: Grouped.padX),
            child: sub.body(context, () => setState(() => _sub = null)),
          ),
        ],
      );
    }

    final now = <Widget>[
      if (!widget.hideGoal && lanes.isNotEmpty)
        SettingsRow(
            icon: 'layers',
            label: 'Lanes',
            subWidget: LaneSub(
                text: laneSummary(lanes, ownAgent: widget.ownAgent),
                providers:
                    laneProviders(lanes, widget.providers, widget.ownProfile)),
            value: running > 0 ? '$running running' : 'All finished',
            chevron: true,
            onTap: widget.onLanes),
      if (widget.onAutonomy != null)
        _prow('activity', 'Automated wakes',
            'Keeps the work moving while you are away', widget.onAutonomy),
      if (widget.onTasks != null)
        _prow('task', 'Tasks', 'Work on the board and its reviews',
            widget.onTasks),
    ];
    final session = <Widget>[
      if (widget.onHandOff != null)
        _prow('transfer', 'Hand off', 'Pass this session to another agent',
            widget.onHandOff),
      if (widget.onFork != null)
        _prow('git-fork', 'Fork from here', 'A new session; this one stays',
            widget.onFork),
      if (widget.onWakes != null)
        _prow('calendar-clock', 'Wakes', 'When this session wakes on its own',
            widget.onWakes),
      _prow('repeat', 'All wakes', 'Every wake on this machine',
          widget.onAllWakes),
    ];
    final auto = _auto;
    final resume = _resume;
    final behaviour = [
      if (auto != null && widget.onAutoSettle != null)
        'Auto-settle ${auto ? 'on' : 'off'}',
      if (resume != null && widget.onResumeMode != null)
        'cold resume ${_modeLabel(resume).toLowerCase()}s',
    ];
    final more = <Widget>[
      if (!widget.hideWorkspace)
        _prow(
            'folder',
            'Workspace',
            [
              if (widget.onFileChanges != null) 'Changes',
              'Git',
              'files',
              if (!widget.hideShell) 'shell',
              'processes',
            ].join(', '), () {
          _drill(context, 'Workspace', (_, back) => _workspace(counts, back));
        }),
      _prow(
          'history',
          'History',
          [
            if (!widget.hideCheckpoints) 'Checkpoints',
            'memory',
            'compact',
          ].join(', '), () {
        _drill(context, 'History', (_, back) => _history(back));
      }),
      if (behaviour.isNotEmpty)
        _prow('sliders', 'Behaviour', behaviour.join(' \u00b7 '), () {
          _drill(
              context,
              'Behaviour',
              (_, __) => SessionBehaviourPage(
                    auto: _auto,
                    resume: _resume,
                    onAuto: widget.onAutoSettle == null
                        ? null
                        : (v) {
                            setState(() => _auto = v);
                            widget.onAutoSettle!(v);
                          },
                    onResume: widget.onResumeMode == null
                        ? null
                        : (m) {
                            setState(() => _resume = m);
                            widget.onResumeMode!(m);
                          },
                  ));
        }),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.header != null)
          Padding(
              padding: EdgeInsets.only(bottom: Grouped.sectionGap - 8),
              child: widget.header!),
        SettingsGroup(header: now.isEmpty ? null : 'Now', children: now),
        SettingsGroup(header: 'Session', children: session),
        SettingsGroup(header: 'More', children: more),
        if (widget.onDelete != null)
          SettingsGroup(children: [
            _prow('trash', 'Delete session',
                'Removes the chat; the workspace stays', widget.onDelete,
                danger: true),
          ]),
      ],
    );
  }

  Widget _workspace(SessionCounts counts, VoidCallback back) => SettingsGroup(
        children: [
          if (widget.onFileChanges != null)
            _prow(
                'file-code',
                'Changes',
                widget.fileChangeCount == 0
                    ? 'Nothing edited yet'
                    : '${widget.fileChangeCount} file${widget.fileChangeCount == 1 ? '' : 's'} changed in this session',
                widget.onFileChanges),
          _prow('git-branch', 'Git', 'Branch, commits and diffs', widget.onGit),
          _prow('folder', 'Files', 'Browse the workspace', widget.onFiles),
          _prow('layers', 'Shared', 'Files the agent shared',
              widget.onDeliverables),
          if (widget.onPullRequests != null)
            _prow('git-commit', 'Pull requests', 'Open on this repository',
                widget.onPullRequests,
                value: counts.openPrs > 0 ? '${counts.openPrs}' : null),
          if (!widget.hideShell)
            _prow('terminal', 'Shell', 'A terminal in the workspace',
                () => _leave(back, widget.onTerm)),
          _prow('processes', 'Processes', 'What is running here',
              widget.onProcesses,
              value: counts.processes > 0 ? '${counts.processes}' : null),
        ],
      );

  Widget _history(VoidCallback back) => SettingsGroup(children: [
        if (!widget.hideCheckpoints)
          _prow(
              'history',
              'Checkpoints',
              'Restore the workspace to an earlier point',
              widget.onCheckpoints),
        _prow('book-marked', 'Memory', 'What this session remembers',
            widget.onMemory),
        _prow(
            'minimize',
            'Compact history',
            'Summarise older turns to free context',
            () => _leave(back, widget.onCompact)),
      ]);

  @override
  Widget build(BuildContext context) {
    if (widget.page) return _pageBuild(context);
    final s = widget.session;
    final runningLanes = s?.lanes.where((l) => l.running).length ?? 0;
    final showLanes = !widget.hideGoal && (s?.lanes.isNotEmpty ?? false);

    final workRows = <Widget>[
      if (widget.onFileChanges != null && !widget.hideWorkspace)
        _row(
            icon: 'file-code',
            label: 'File changes',
            detail: widget.fileChangeCount == 0
                ? 'Nothing edited yet'
                : '${widget.fileChangeCount} file${widget.fileChangeCount == 1 ? '' : 's'} changed in this session',
            onTap: widget.onFileChanges),
      if (widget.onTasks != null)
        _row(
            icon: 'task',
            label: 'Tasks',
            detail: 'Work on the board and its reviews',
            onTap: widget.onTasks),
      _row(
          icon: 'repeat',
          label: 'All wakes',
          detail: 'Every wake on this machine',
          onTap: widget.onAllWakes),
    ];
    final historyRows = <Widget>[
      if (!widget.hideCheckpoints)
        _row(
            icon: 'history',
            label: 'Checkpoints',
            detail: 'Restore the workspace to an earlier point',
            onTap: widget.onCheckpoints),
      _row(
          icon: kMobile ? 'book-marked' : 'brain',
          label: 'Memory',
          detail: 'What this session remembers',
          onTap: widget.onMemory),
      _row(
          icon: 'minimize',
          label: 'Compact history',
          detail: 'Summarise older turns to free context',
          onTap: widget.onCompact),
    ];
    final sessionRows = <Widget>[
      if (widget.onAutonomy != null)
        _row(
            icon: 'activity',
            label: 'Automated wakes',
            detail: 'Keeps the work moving while you are away',
            onTap: widget.onAutonomy),
      if (_autoSettleRow() case final row?) row,
      if (_resumeModeRow() case final row?) row,
      if (widget.onHandOff != null)
        _row(
            icon: 'transfer',
            label: 'Hand off',
            detail: 'Pass this session to another agent',
            onTap: widget.onHandOff),
    ];
    final tiles = <Widget>[
      if (showLanes)
        SessionFaceTile(
            icon: 'layers',
            label: 'Lanes',
            detail: runningLanes > 0 ? '$runningLanes running' : 'All finished',
            onTap: widget.onLanes),
      if (widget.onWakes != null)
        SessionFaceTile(
            icon: 'calendar-clock',
            label: 'Wakes',
            detail: 'This session',
            onTap: widget.onWakes!),
      if (widget.onFork != null)
        SessionFaceTile(
            icon: 'git-branch',
            label: 'Fork',
            detail: 'From this point',
            onTap: widget.onFork!),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.header != null) widget.header!,
        if (tiles.isNotEmpty) ...[
          SizedBox(height: S.s8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < tiles.length; i++) ...[
                  if (i > 0) SizedBox(width: S.s8),
                  Expanded(child: tiles[i]),
                ],
              ],
            ),
          ),
        ],
        if (!widget.hideWorkspace) ...[
          SizedBox(height: S.s8),
          SessionShortcutStrip(
            counts: s?.counts ?? const SessionCounts(),
            onGit: widget.onGit,
            onFiles: widget.onFiles,
            onDeliverables: widget.onDeliverables,
            onPullRequests: widget.onPullRequests,
            onTerm: widget.hideShell ? null : widget.onTerm,
            onProcesses: widget.onProcesses,
          ),
        ],
        _group('Work', workRows),
        _group('History', historyRows),
        _group('Session', sessionRows),
      ],
    );
  }
}

/// Agent character, session title and `Agent · branch` over the actions.
class SessionActionsHeader extends StatelessWidget {
  const SessionActionsHeader({
    super.key,
    required this.agentId,
    required this.title,
    required this.agentName,
    this.branch,
  });

  final String agentId;
  final String title;
  final String agentName;
  final String? branch;

  @override
  Widget build(BuildContext context) {
    final b = (branch ?? '').trim();
    return Row(children: [
      AgentMochi(agentId, size: 40),
      SizedBox(width: S.s12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(17, weight: W.title, color: AppColors.fg1)),
            Row(children: [
              Text(agentName, style: sans(12, color: AppColors.fg3)),
              if (b.isNotEmpty) ...[
                SizedBox(width: S.s6),
                AppIcon('git-branch', size: 12, color: AppColors.fg3),
                SizedBox(width: S.s4),
                Flexible(
                  child: Text(b,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(12, color: AppColors.fg3)),
                ),
              ],
            ]),
          ],
        ),
      ),
    ]);
  }
}

/// A face tile: icon, title and a two-line detail on a rounded surface.
class SessionFaceTile extends StatelessWidget {
  const SessionFaceTile({
    super.key,
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final String icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(R.of(16)),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.of(16)),
          onTap: () {
            tapHaptic();
            onTap();
          },
          child: Container(
            padding: EdgeInsets.all(S.of(12)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.of(16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(icon, size: 17, color: AppColors.accent),
                SizedBox(height: S.s8),
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(14, weight: W.label, color: AppColors.fg1)),
                SizedBox(height: S.s2),
                Text(detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, color: AppColors.fg3)),
              ],
            ),
          ),
        ),
      );
}

class SessionShortcutStrip extends StatelessWidget {
  final SessionCounts counts;
  final VoidCallback onGit;
  final VoidCallback onFiles;
  final VoidCallback onDeliverables;
  final VoidCallback? onPullRequests;
  final VoidCallback? onTerm;
  final VoidCallback onProcesses;

  const SessionShortcutStrip({
    super.key,
    required this.counts,
    required this.onGit,
    required this.onFiles,
    required this.onDeliverables,
    this.onPullRequests,
    this.onTerm,
    required this.onProcesses,
  });

  @override
  Widget build(BuildContext context) {
    final shortcuts = <Widget>[
      SessionShortcutTile(
        icon: 'git-branch',
        label: 'Git',
        onTap: onGit,
        count: counts.changedFiles,
      ),
      SessionShortcutTile(icon: 'folder', label: 'Files', onTap: onFiles),
      SessionShortcutTile(
          icon: 'layers', label: 'Shared', onTap: onDeliverables),
      if (onPullRequests != null)
        SessionShortcutTile(
          icon: 'git-commit',
          label: 'PRs',
          onTap: onPullRequests!,
          count: counts.openPrs,
        ),
      if (onTerm != null)
        SessionShortcutTile(icon: 'terminal', label: 'Shell', onTap: onTerm!),
      SessionShortcutTile(
        icon: 'processes',
        label: 'Processes',
        onTap: onProcesses,
        count: counts.processes,
      ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: shortcuts),
    );
  }
}

class SessionShortcutTile extends StatelessWidget {
  final String icon;
  final String label;
  final VoidCallback onTap;
  final int count;

  const SessionShortcutTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.count = 0,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kMobile ? 18 : R.of(7)),
        child: SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.surface1,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: AppColors.fg1.withValues(alpha: 0.08)),
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(icon, size: 19, color: AppColors.fg1),
                  ),
                  if (count > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 18),
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: AppColors.accentFill,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: AppColors.bg, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          count > 99 ? '99+' : '$count',
                          style: mono(10,
                              weight: W.label, color: AppColors.accentFg),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, color: AppColors.fg2)),
            ]),
          ),
        ),
      );
}


/// An answer to a question, in the form of an approval's command: a faint
/// panel, its number, the answer and what it means on one line.
class _TightChoice extends StatefulWidget {
  const _TightChoice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.number,
    this.description,
    this.recommended = false,
    this.quiet = false,
    this.disabled = false,
  });
  final String label;
  final String? number;
  final String? description;
  final bool recommended;
  final bool selected;
  final bool quiet;
  final bool disabled;
  final VoidCallback onTap;

  @override
  State<_TightChoice> createState() => _TightChoiceState();
}

class _TightChoiceState extends State<_TightChoice> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final on = !widget.disabled;
    final lit = on && (_hover || _focus);
    final desc = widget.description?.trim() ?? '';
    final fill = AppColors.fg1.withValues(
        alpha: widget.selected
            ? .12
            : lit
                ? .08
                : .05);
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: widget.selected,
        enabled: on,
        child: FocusableActionDetector(
          enabled: on,
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          mouseCursor: on ? SystemMouseCursors.click : SystemMouseCursors.basic,
          actions: {
            ActivateIntent:
                CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: on ? widget.onTap : null,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                  color: fill, borderRadius: BorderRadius.circular(9)),
              foregroundDecoration: deskFocusRing(_focus, 9),
              child: Row(children: [
                if (widget.number != null) ...[
                  SizedBox(
                    width: 12,
                    child: Text(widget.number!,
                        style: sans(12,
                            height: 18 / 12,
                            color: AppColors.fg3,
                            tabular: true)),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  flex: 0,
                  child: Text(widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13,
                          height: 20 / 13,
                          color:
                              widget.quiet ? AppColors.fg3 : AppColors.fg1)),
                ),
                if (desc.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(desc,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            sans(12, height: 18 / 12, color: AppColors.fg3)),
                  ),
                ] else
                  const Spacer(),
                if (widget.recommended) ...[
                  const SizedBox(width: 10),
                  Text('Suggested',
                      style: sans(12, height: 18 / 12, color: AppColors.fg3)),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The phone's ask, one compact row: a dot and what it is for, the
/// command, then Approve and Deny at the right, finger-sized.
class PhoneAskRow extends StatelessWidget {
  const PhoneAskRow({
    super.key,
    required this.say,
    this.note,
    required this.command,
    required this.onApprove,
    required this.onDeny,
    this.onAlways,
    this.alwaysLabel = 'Always allow',
    this.count,
    this.busy = false,
  });
  final String say;

  /// Why, under a titled ask.
  final String? note;
  final String command;
  final String? count;
  final bool busy;
  final String alwaysLabel;
  final VoidCallback onApprove;
  final VoidCallback onDeny;
  final VoidCallback? onAlways;

  Widget _btn(String label, VoidCallback? onTap, {required bool primary}) =>
      Semantics(
        button: true,
        enabled: !busy,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : onTap,
          child: Opacity(
            opacity: busy ? .5 : 1,
            child: Container(
              constraints: BoxConstraints(minHeight: kTapTarget, minWidth: 64),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: primary
                    ? AppColors.fg1
                    : AppColors.fg1.withValues(alpha: Desk.light ? .07 : .09),
                borderRadius: BorderRadius.circular(kTapTarget / 2),
              ),
              child: Text(label,
                  maxLines: 1,
                  style: sans(15,
                      color: primary ? AppColors.bg : AppColors.fg1)),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final code = mono(13, height: 18 / 13, color: AppColors.fg1);
    final box = command.isEmpty
        ? null
        : Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            decoration: BoxDecoration(
              color: AppColors.fg1.withValues(alpha: Desk.light ? .05 : .06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(command,
                maxLines: 4, overflow: TextOverflow.ellipsis, style: code),
          );
    final approve = _btn('Approve', onApprove, primary: true);
    final deny = _btn('Deny', onDeny, primary: false);
    return Semantics(
      container: true,
      label: 'Needs your approval',
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
        decoration: BoxDecoration(
          color: Desk.askFill,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 7, right: 10),
                child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                        color: Desk.needsLabel, shape: BoxShape.circle)),
              ),
              Expanded(
                child: Text(say,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(15, height: 20 / 15, color: AppColors.fg1)),
              ),
              if (count != null) ...[
                const SizedBox(width: 8),
                Text(count!, style: sans(13, height: 20 / 13, color: AppColors.fg3)),
              ],
            ]),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(left: 17, top: 2),
                child: Text(note!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13.5, height: 18 / 13.5, color: AppColors.fg2)),
              ),
            const SizedBox(height: 8),
            Flexible(child: LayoutBuilder(builder: (context, c) {
              // A short command shares its line with the two buttons.
              final p = TextPainter(
                  text: TextSpan(text: command, style: code),
                  textDirection: TextDirection.ltr,
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1)
                ..layout();
              final fits = onAlways == null &&
                  !command.contains('\n') &&
                  p.width + 24 <= c.maxWidth - 168;
              if (fits) {
                return Row(children: [
                  Expanded(child: box ?? const SizedBox.shrink()),
                  const SizedBox(width: 8),
                  approve,
                  const SizedBox(width: 6),
                  deny,
                ]);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // A long command scrolls; the buttons always show.
                  if (box != null)
                    Flexible(child: SingleChildScrollView(child: box)),
                  const SizedBox(height: 8),
                  Row(children: [
                    if (onAlways != null)
                      Flexible(
                        child: TapDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: busy ? null : onAlways,
                          child: ConstrainedBox(
                            constraints:
                                BoxConstraints(minHeight: kTapTarget),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: 1,
                              child: Text(alwaysLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sans(14, color: AppColors.fg2)),
                            ),
                          ),
                        ),
                      ),
                    const Spacer(),
                    approve,
                    const SizedBox(width: 6),
                    deny,
                  ]),
                ],
              );
            })),
          ],
        ),
      ),
    );
  }
}

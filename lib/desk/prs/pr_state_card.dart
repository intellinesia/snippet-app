part of '../../screens/pull_request_detail.dart';

/// A 32px labelled button in the reader.
class _PrButton extends StatelessWidget {
  const _PrButton(this.label,
      {super.key, required this.onTap, this.primary = false, this.icon});
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  /// On its own when [label] is only spoken.
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final ink = onTap == null
        ? AppColors.fg2
        : primary
            ? AppColors.accentFg
            : AppColors.fg1;
    final fill = onTap == null
        ? AppColors.surface3
        : primary
            ? AppColors.accent
            : Desk.secondaryFill;
    return ReaderPressable(
      label: label,
      onTap: onTap,
      radius: Desk.buttonRadius(28),
      fill: fill,
      outlined: !primary,
      hoverFill: fill.fade(0.86),
      child: Stack(children: [
        if (primary && onTap != null)
          Positioned.fill(
              child: ReaderPrimaryEdge(radius: Desk.buttonRadius(28))),
        ConstrainedBox(
          // Small, as a Mac's buttons are.
          constraints: const BoxConstraints(minHeight: 28, minWidth: 28),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: icon == null ? 10 : 6, vertical: 4),
            child: icon == null
                ? Text(label,
                    maxLines: 1,
                    softWrap: false,
                    style: sans(13,
                        height: 20 / 13, weight: W.label, color: ink))
                : SizedBox(
                    height: 20, child: AppIcon(icon!, size: 15, color: ink)),
          ),
        ),
      ]),
    );
  }
}

/// Where the pull request stands, its checks, and the one thing to do next.
class _PrStateCard extends PrMergeBox {
  const _PrStateCard({
    super.key,
    required super.client,
    required super.session,
    required super.pr,
    required super.status,
    required super.onDone,
  });

  @override
  State<PrMergeBox> createState() => _PrStateCardState();
}

class _PrStateCardState extends _PrMergeBoxState {
  bool _checksOpen = false;

  bool get _next => prMergeIsNext(widget.pr);

  String get _mergeName => switch (_method) {
        'squash' => 'Squash and merge',
        'rebase' => 'Rebase and merge',
        _ => 'Merge',
      };

  void _state(String action, String done) => _run(
      () => widget.client.prState(widget.session, _s.number, action), done);

  void _confirm() => setState(() {
        _prefill();
        _confirming = true;
      });

  List<Widget> _actions(PrVerdict v) {
    VoidCallback? on(VoidCallback f) => _busy ? null : f;
    switch (v.act) {
      case PrAct.none:
        return const [];
      case PrAct.ready:
        return [
          _PrButton('Mark ready for review',
              onTap: on(() => _state('ready', 'Marked ready for review'))),
        ];
      case PrAct.reopen:
        return [
          _PrButton('Reopen',
              onTap: on(() => _state('reopen', 'Reopened #${_s.number}'))),
        ];
      case PrAct.auto:
        return [
          _PrButton('Disable auto-merge',
              onTap: on(() => _run(
                  () => widget.client
                      .mergePr(widget.session, _s.number, disableAuto: true),
                  'Auto-merge disabled'))),
        ];
      case PrAct.resolve:
        return [
          _PrButton('Resolve on GitHub',
              onTap: on(() => launchUrl(Uri.parse('${_s.url}/conflicts'),
                  mode: LaunchMode.externalApplication))),
        ];
      case PrAct.update || PrAct.merge:
        final auto = !_ready && widget.status.autoMerge;
        final can = _ready || widget.status.isAdmin || auto;
        return [
          if (v.act == PrAct.update)
            Builder(
                builder: (anchor) => _PrButton('Update branch',
                    onTap: on(() => _update(anchor)))),
          if (can && !_confirming)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: _PrButton(
                    auto && !widget.status.isAdmin
                        ? 'Enable auto-merge'
                        : _mergeName,
                    primary: _next,
                    onTap: on(_confirm)),
              ),
              if (widget.status.mergeMethods.length > 1) ...[
                const SizedBox(width: 2),
                Builder(
                    builder: (anchor) => _PrButton('Merge method',
                        icon: 'chevron-down',
                        primary: _next,
                        onTap: on(() => _pickMethod(anchor)))),
              ],
            ]),
        ];
    }
  }

  /// A check under the strip: its icon on the icon line, its name on the
  /// text line, as a step in the chats.
  Widget _row(String icon, String label, String detail,
          {bool warn = false, VoidCallback? onTap, Widget? trailing}) =>
      ReaderPressable(
        onTap: onTap,
        radius: 7,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(children: [
            SizedBox(
              width: kGridText,
              child: Padding(
                padding: const EdgeInsets.only(left: kGridIconLeft + 1),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AppIcon(icon,
                      size: 14,
                      color: warn ? AppColors.danger : Desk.readerIcon),
                ),
              ),
            ),
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: label,
                      style: sans(13,
                          height: 18 / 13,
                          color: warn ? AppColors.danger : AppColors.fg1)),
                  if (detail.isNotEmpty) ...[
                    const WidgetSpan(child: SizedBox(width: 8)),
                    TextSpan(
                        text: detail,
                        style: sans(12, height: 18 / 12, color: Desk.time)),
                  ],
                ]),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
          ]),
        ),
      );

  static String _names(List<String> who) => switch (who.length) {
        1 => who.single,
        2 => '${who[0]} and ${who[1]}',
        _ => '${who[0]} and ${who.length - 1} others',
      };

  /// Where it stands, in a few plain parts: the review, conflicts, checks,
  /// and anything else that holds it. Red only where something is wrong.
  ({List<(String, bool)> parts, String? face, String icon, bool warn})
      _standing(PrVerdict v) {
    final pr = widget.pr;
    final parts = <(String, bool)>[];
    String? face;
    if (_s.state != 'OPEN') {
      parts.add((v.title, false));
    } else if (_s.draft) {
      parts.add(('Draft', false));
    } else {
      final reviews = prReviewStates(pr);
      List<String> who(String state) =>
          [for (final (r, st) in reviews) if (st == state) r];
      final asked = who('Changes requested');
      final waiting = who('Waiting');
      final approved = who('Approved');
      if (asked.isNotEmpty) {
        parts.add(('Changes requested by ${_names(asked)}', true));
        face = asked.first;
      } else if (waiting.isNotEmpty) {
        parts.add(('Waiting for review from ${_names(waiting)}', false));
        face = waiting.first;
      } else if (approved.isNotEmpty) {
        parts.add(('Approved by ${_names(approved)}', false));
        face = approved.first;
      } else if (_s.reviewDecision == 'REVIEW_REQUIRED' ||
          v.title == 'Waiting for a review') {
        parts.add(('Waiting for review', false));
      } else if (v.title == 'Ready to merge') {
        parts.add((v.title, false));
      }
      switch (v.act) {
        case PrAct.auto:
          parts.add((v.title, false));
        case PrAct.update:
          parts.add(('Out of date with ${_s.base}', false));
        default:
          if (v.title.endsWith('rules are not met yet')) {
            parts.add((v.title, false));
          }
      }
      parts.add(switch (pr.mergeable) {
        'MERGEABLE' => ('No conflicts', false),
        'CONFLICTING' => ('Conflicts with ${_s.base}', true),
        _ => ('Checking for conflicts', false),
      });
    }
    final warn = parts.any((p) => p.$2) ||
        _s.checks.any((c) => c.state == ChecksState.failing);
    final icon = switch (_s.state) {
      'MERGED' => 'git-branch',
      'CLOSED' => 'close',
      _ => warn ? 'alert-triangle' : 'check',
    };
    return (parts: parts, face: face, icon: icon, warn: warn);
  }

  /// The checks' words, only when one failed: its name in red, which opens
  /// the checks in place under the strip. Passing and running checks say
  /// nothing; the ring around the strip's mark shows them.
  Widget? _checksPart() {
    final text = _s.state == 'OPEN' ? prChecksWords(_s.checks) : null;
    if (text == null) return null;
    return DeskPress(
      key: const ValueKey('pr-checks-toggle'),
      label: text,
      onTap: () => setState(() => _checksOpen = !_checksOpen),
      builder: (context, state) => Row(mainAxisSize: MainAxisSize.min, children: [
        Text(text,
            style: sans(13, height: 18 / 13, color: AppColors.danger)),
        const SizedBox(width: 3),
        AppIcon(_checksOpen ? 'chevron-up' : 'chevron-down',
            size: 12, color: AppColors.danger),
      ]),
    );
  }

  bool _passedOpen = false;

  /// The checks under the strip: failed first, then running; two or more
  /// passed ones fold into one quiet line that opens them.
  List<Widget> _checkRows() {
    final checks = _s.checks;
    final passed = [for (final c in checks) if (c.state == ChecksState.passing) c];
    final fold = passed.length >= 2 && !_passedOpen;
    return [
      for (final c in checks.where((c) => c.state == ChecksState.failing))
        _prCheckRow(c, _row, onAsk: _askFix),
      for (final c in checks.where((c) => c.state == ChecksState.pending))
        _prCheckRow(c, _row, onAsk: _askFix),
      if (fold)
        KeyedSubtree(
          key: const ValueKey('pr-passed-checks'),
          child: _row('check', '${passed.length} checks passed', '',
              onTap: () => setState(() => _passedOpen = true),
              trailing: AppIcon('chevron-down', size: 12, color: Desk.time)),
        )
      else
        for (final c in passed) _prCheckRow(c, _row, onAsk: _askFix),
    ];
  }

  /// The agent this session is, who can be asked to fix a failed check.
  String? get _agent =>
      displayAgentIdForSessionId(widget.session, knownSessions.values);

  final _asked = <String>{};

  /// Hands a failed check to the session's agent, as a message from you.
  VoidCallback? _askFix(PrCheck c) {
    final agent = _agent;
    if (agent == null || c.state != ChecksState.failing) return null;
    if (_asked.contains(c.name)) return null;
    return () => _run(() async {
          await widget.client.sendAgentMessage(
            toAgentId: agent,
            originSession: widget.session,
            idempotencyKey: 'pr-${_s.number}-check-${c.name}',
            body: 'The check "${c.name}" failed on pull request '
                '#${_s.number}${c.url.isEmpty ? '' : ' (${c.url})'}. '
                'Please find out why and fix it.',
          );
          if (mounted) setState(() => _asked.add(c.name));
        }, 'Asked the agent to look at ${c.name}');
  }

  @override
  Widget build(BuildContext context) {
    final v = prVerdict(widget.pr);
    final actions = _actions(v);
    final st = _standing(v);
    final dot = Text('  \u00b7  ',
        style: sans(13, height: 18 / 13, color: Desk.time));
    final checks = _checksPart();
    final words = Semantics(
      header: true,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 2,
        children: [
          for (final (i, (text, bad)) in st.parts.indexed) ...[
            if (i > 0) dot,
            Text(text,
                style: sans(13,
                    height: 18 / 13,
                    color: bad
                        ? AppColors.danger
                        : i == 0
                            ? AppColors.fg1
                            : AppColors.fg2)),
          ],
          if (checks != null) ...[if (st.parts.isNotEmpty) dot, checks],
        ],
      ),
    );
    // The checks as a ring around the strip's mark, which opens them.
    final checksShown = _s.state == 'OPEN' ? _s.checks : const <PrCheck>[];
    final ring = PrChecksRing(
      key: const ValueKey('pr-status-ring'),
      checks: checksShown,
      size: 26,
      stroke: 1.75,
      child: st.face != null
          ? _PrFace(st.face!, size: 18)
          : AppIcon(st.icon,
              size: 13, color: st.warn ? AppColors.danger : Desk.readerIcon),
    );
    final lead = SizedBox(
      width: kGridText,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: kGridIcon - 13),
          child: checksShown.isEmpty
              ? ring
              : DeskTip(
                  title: _checksOpen ? 'Hide the checks' : 'Show the checks',
                  child: DeskPress(
                    key: const ValueKey('pr-ring-toggle'),
                    label: prChecksLabel(checksShown),
                    onTap: () => setState(() => _checksOpen = !_checksOpen),
                    builder: (context, state) => ring,
                  ),
                ),
        ),
      ),
    );
    final buttons = Wrap(spacing: 6, runSpacing: 6, children: actions);
    // One strip between two hairlines, as the chats' facts are: no card.
    return Container(
      key: const ValueKey('pr-state-card'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
          border: Border(
              top: BorderSide(color: Desk.factsLine),
              bottom: BorderSide(color: Desk.factsLine))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, box) {
          final large = MediaQuery.textScalerOf(context).scale(100) > 150;
          final below = actions.isNotEmpty && (large || box.maxWidth < 520);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32),
                  child: Row(children: [
                    lead,
                    Expanded(child: words),
                    if (actions.isNotEmpty && !below) ...[
                      const SizedBox(width: 12),
                      buttons,
                    ],
                  ]),
                ),
                if (below)
                  Padding(
                      padding: const EdgeInsets.only(left: kGridText, top: 6),
                      child: buttons),
              ]);
        }),
        if (_checksOpen) ..._checkRows(),
        if (_confirming && v.act != PrAct.none)
          Padding(
              padding: const EdgeInsets.only(left: kGridText),
              child: _form()),
      ]),
    );
  }

  Widget _named(String name, TextEditingController c, {int lines = 1}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ExcludeSemantics(
            child: Text(name,
                style: sans(13,
                    height: 18 / 13, weight: W.label, color: AppColors.fg1))),
        const SizedBox(height: 6),
        Semantics(
            label: name,
            child: _field(c, '',
                lines: lines,
                style: sans(14, height: 20 / 14, color: AppColors.fg1))),
      ]);

  Widget _form() {
    final blocked = !_ready;
    final auto = blocked && widget.status.autoMerge && !_admin;
    final n = widget.pr.commits.length;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_method == 'rebase')
          Text(
              'The $n ${n == 1 ? 'commit' : 'commits'} from ${_s.head} will be '
              'rebased onto ${_s.base}.',
              style: sans(13.5, height: 20 / 13.5, color: Desk.time))
        else ...[
          _named('Title', _subject),
          const SizedBox(height: 12),
          _named('Description', _body, lines: 4),
        ],
        const SizedBox(height: 8),
        _check(_deleteBranch, 'Delete ${_s.head} after merging',
            (v) => setState(() => _deleteBranch = v)),
        if (blocked && widget.status.isAdmin)
          _check(
              _admin,
              'Merge without waiting for requirements to be met '
              '(bypass branch protections)',
              (v) => setState(() => _admin = v)),
        const SizedBox(height: 12),
        Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              _PrButton('Cancel',
                  onTap:
                      _busy ? null : () => setState(() => _confirming = false)),
              if (auto)
                _PrButton('Enable auto-merge',
                    primary: _next, onTap: _busy ? null : _enableAuto)
              else
                _PrButton(_mergeName,
                    primary: _next,
                    onTap: _busy || (blocked && !_admin) ? null : _merge),
            ]),
      ]),
    );
  }
}

VoidCallback? _openCheck(PrCheck c) => c.url.isEmpty
    ? null
    : () => launchUrl(Uri.parse(c.url), mode: LaunchMode.externalApplication);

Widget _prCheckRow(
        PrCheck c,
        Widget Function(String icon, String label, String detail,
                {bool warn, VoidCallback? onTap, Widget? trailing})
            row,
        {VoidCallback? Function(PrCheck c)? onAsk}) =>
    row(
      switch (c.state) {
        ChecksState.failing => 'alert-triangle',
        ChecksState.pending => 'clock',
        _ => 'check',
      },
      c.name,
      [
        switch (c.state) {
          ChecksState.failing => 'Failed',
          ChecksState.pending => 'Running',
          _ => 'Passed',
        },
        if (c.workflow.isNotEmpty) c.workflow,
      ].join(', '),
      warn: c.state == ChecksState.failing,
      onTap: _openCheck(c),
      trailing: switch (onAsk?.call(c)) {
        final ask? => _PrButton('Ask the agent to fix', onTap: ask),
        _ => null,
      },
    );

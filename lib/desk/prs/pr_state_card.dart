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
      radius: 9,
      fill: fill,
      outlined: !primary,
      hoverFill: fill.fade(0.86),
      child: Stack(children: [
        if (primary && onTap != null)
          const Positioned.fill(child: ReaderPrimaryEdge(radius: 9)),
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

  Widget _row(String icon, String label, String detail,
          {bool warn = false, VoidCallback? onTap, Widget? trailing}) =>
      ReaderPressable(
        onTap: onTap,
        radius: 8,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(children: [
            AppIcon(icon,
                size: 14, color: warn ? AppColors.danger : Desk.readerIcon),
            const SizedBox(width: 8),
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: label,
                      style: sans(13,
                          height: 18 / 13,
                          weight: W.label,
                          color: AppColors.fg1)),
                  if (detail.isNotEmpty) ...[
                    const WidgetSpan(child: SizedBox(width: 8)),
                    TextSpan(
                        text: detail,
                        style: sans(12, height: 18 / 12, color: Desk.time)),
                  ],
                ]),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 6), trailing],
          ]),
        ),
      );

  List<Widget> _rows() {
    final checks = _s.checks;
    final failed = checks.where((c) => c.state == ChecksState.failing).toList();
    final passed = checks.where((c) => c.state == ChecksState.passing).length;
    final names = failed.isEmpty
        ? checks.length == 1
            ? ', ${checks.single.name}'
            : ''
        : ', ${failed.map((c) => c.name).join(', ')}';
    return [
      if (_s.state == 'OPEN')
        switch (widget.pr.mergeable) {
          'MERGEABLE' => _row('check', 'No conflicts', 'with ${_s.base}'),
          'CONFLICTING' =>
            _row('alert-triangle', 'Conflicts', 'with ${_s.base}', warn: true),
          _ => _row('clock', 'Checking for conflicts', 'with ${_s.base}'),
        },
      if (checks.isNotEmpty)
        _row(
          switch (rollup(checks)) {
            ChecksState.failing => 'alert-triangle',
            ChecksState.pending => 'clock',
            _ => 'check',
          },
          switch (rollup(checks)) {
            ChecksState.failing => 'Checks failed',
            ChecksState.pending => 'Checks running',
            _ => 'Checks passed',
          },
          failed.isEmpty
              ? '$passed of ${checks.length}$names'
              : '${failed.length} of ${checks.length}$names',
          warn: failed.isNotEmpty,
          onTap: checks.length == 1
              ? _openCheck(checks.single)
              : () => setState(() => _checksOpen = !_checksOpen),
          trailing: checks.length == 1
              ? null
              : AppIcon(_checksOpen ? 'chevron-up' : 'chevron-down',
                  size: 14, color: Desk.time),
        ),
      if (_checksOpen && checks.length > 1)
        for (final c in checks)
          Padding(
              padding: const EdgeInsets.only(left: 22),
              child: _prCheckRow(c, _row, onAsk: _askFix)),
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
    final large = MediaQuery.textScalerOf(context).scale(100) > 150;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (v.warn) ...[
            AppIcon('alert-triangle', size: 14, color: AppColors.danger),
            const SizedBox(width: 8),
          ],
          Flexible(
              child: Semantics(
                  header: true,
                  child: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: v.title,
                        style: sans(13,
                            height: 18 / 13,
                            weight: W.label,
                            color: AppColors.fg1)),
                    if (v.detail.isNotEmpty) ...[
                      const WidgetSpan(child: SizedBox(width: 8)),
                      TextSpan(
                          text: v.detail,
                          style: sans(12, height: 18 / 12, color: Desk.time)),
                    ],
                  ])))),
        ]),
        const SizedBox(height: 2),
        ..._rows(),
      ],
    );
    // One quiet strip between two hairlines, as the chats' facts are: no
    // card and no outline.
    return Container(
      key: const ValueKey('pr-state-card'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
          border: Border(
              top: BorderSide(color: Desk.factsLine),
              bottom: BorderSide(color: Desk.factsLine))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, box) {
          if (actions.isEmpty) return body;
          final buttons = Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: actions);
          return large || box.maxWidth < 440
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [body, const SizedBox(height: 8), buttons])
              : Row(children: [
                  Expanded(child: body),
                  const SizedBox(width: 16),
                  ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.5),
                      child: buttons),
                ]);
        }),
        if (_confirming && v.act != PrAct.none) _form(),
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

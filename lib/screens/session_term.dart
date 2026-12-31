part of 'session.dart';

String _activityElapsed(String? startedAt, DateTime fallback) {
  final parsed = DateTime.tryParse(startedAt ?? '');
  final start = parsed?.toLocal() ?? fallback;
  final d = DateTime.now().difference(start);
  final secs = d.inSeconds.clamp(0, 24 * 3600);
  final m = secs ~/ 60;
  final s = secs % 60;
  return m > 0 ? '${m}m ${s}s' : '${s}s';
}

class _CompactingStatus extends StatefulWidget {
  final String? startedAt;
  final String? detail;
  final String agentId;
  const _CompactingStatus(
      {this.startedAt, this.detail, this.agentId = 'snippet'});
  @override
  State<_CompactingStatus> createState() => _CompactingStatusState();
}

class _CompactingStatusState extends State<_CompactingStatus> {
  late final DateTime _mountedAt = DateTime.now();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _elapsed => _activityElapsed(widget.startedAt, _mountedAt);

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final detail = widget.detail?.trim() ?? '';
    return Padding(
      padding: EdgeInsets.only(bottom: S.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            SizedBox(
                width: 22,
                child: Center(
                    child: AgentMochi(widget.agentId,
                        size: 19, state: AgentCharacterState.working))),
            SizedBox(width: S.s8),
            Expanded(
              child: Shimmer(
                color: AppColors.accent,
                child: Text('Compacting context…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, color: Colors.white)),
              ),
            ),
            SizedBox(width: S.s8),
            Text(_elapsed,
                style: sans(12, color: AppColors.fg3, tabular: true)),
          ]),
          if (detail.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: S.s6),
              child: Text(detail,
                  style: sans(13, height: 1.4, color: AppColors.fg3)),
            ),
        ],
      ),
    );
  }
}

/// Tool calls since the last thing the user said.
int _turnToolCalls(List<Map<String, dynamic>> events) {
  var n = 0;
  for (var i = events.length - 1; i >= 0; i--) {
    final k = events[i]['kind'];
    if (k == 'user_input' || k == 'steer') break;
    if (k == 'tool_call') n++;
  }
  return n;
}

class _ChurningStatus extends StatefulWidget {
  final String? startedAt;
  final String thinking;
  final String agentId;
  final int steps;
  const _ChurningStatus(
      {this.startedAt,
      this.thinking = '',
      this.agentId = 'snippet',
      this.steps = 0});
  @override
  State<_ChurningStatus> createState() => _ChurningStatusState();
}

class _ChurningStatusState extends State<_ChurningStatus> {
  static const _verbs = [
    'Churning',
    'Pondering',
    'Rummaging',
    'Noodling',
    'Tinkering',
    'Scheming',
    'Weaving',
    'Sifting',
    'Puttering',
    'Brewing',
    'Fiddling',
    'Mulling',
    'Foraging',
    'Juggling',
    'Unraveling',
    'Conjuring',
    'Whittling',
    'Riffling',
    'Plotting',
    'Kneading',
  ];

  late final DateTime _mountedAt = DateTime.now();
  late final math.Random _rng = math.Random();
  Timer? _tick;
  Timer? _swap;
  late String _verb = _verbs[_rng.nextInt(_verbs.length)];
  bool _open = true;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _scheduleSwap();
  }

  void _scheduleSwap() {
    final wait = Duration(milliseconds: 2800 + _rng.nextInt(4200));
    _swap?.cancel();
    _swap = Timer(wait, () {
      if (!mounted) return;
      String next;
      do {
        next = _verbs[_rng.nextInt(_verbs.length)];
      } while (next == _verb && _verbs.length > 1);
      setState(() => _verb = next);
      _scheduleSwap();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _swap?.cancel();
    super.dispose();
  }

  String get _elapsed => _activityElapsed(widget.startedAt, _mountedAt);

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final thought = widget.thinking.trim();
    if (!kMobile) {
      // Desktop: "Churning 1m 42s" on one quiet line.
      // Tight: on the transcript's grid. In a session the agent is the only
      // one there, so a quiet mark stands in for its face.
      final bare = kStepsRight && widget.agentId != 'lead';
      return GridPad(
        padding: kTightChat
            ? EdgeInsets.only(left: TranscriptGrid.of(context).iconLeft, top: 1, bottom: 1)
            : const EdgeInsets.only(top: 2, bottom: 6),
        // The same line as a running step's: a turning ring, the words
        // under a soft sweep, and the time after a dot.
        child: Row(children: [
          SizedBox(
              width: kTightChat ? 16 : 20,
              height: 20,
              child: Center(
                  child: bare
                      ? LiveRing(
                          size: 12,
                          color: AppColors.fg2.withValues(alpha: .85))
                      : AgentMochi(widget.agentId,
                          size: kTightChat ? 16 : 18,
                          state: AgentCharacterState.working))),
          SizedBox(width: kTightChat ? kInlineIconGap : 8),
          Shimmer(
            color: AppColors.fg3,
            peak: AppColors.fg1,
            child: SwapText(_verb,
                maxLines: 1, style: sans(12, height: 18 / 12, color: AppColors.fg2)),
          ),
          Text(' \u00b7 ',
              style: sans(12, height: 18 / 12, color: AppColors.fg3)),
          Text(_elapsed,
              style: sans(12, height: 18 / 12, color: AppColors.fg3, tabular: true)),
        ]),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: S.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap:
                thought.isEmpty ? null : () => setState(() => _open = !_open),
            child: Row(
              children: [
                SizedBox(
                    width: 22,
                    child: Center(
                        child: AgentMochi(widget.agentId,
                            size: 19, state: AgentCharacterState.working))),
                SizedBox(width: S.s8),
                Expanded(
                  child: Shimmer(
                    color: AppColors.accent,
                    child: SwapText('$_verb…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13, color: Colors.white)),
                  ),
                ),
                SizedBox(width: S.s8),
                Text(_elapsed,
                    style: sans(12, color: AppColors.fg3, tabular: true)),
                if (thought.isNotEmpty) ...[
                  SizedBox(width: S.s6),
                  DisclosureChevron(
                      open: _open,
                      size: 13,
                      color: AppColors.accent.withValues(alpha: 0.7)),
                ],
              ],
            ),
          ),
          Reveal(
            show: _open && thought.isNotEmpty,
            child: Padding(
              padding: EdgeInsets.only(top: S.s6),
              child: ThinkingMarkdown(data: thought),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClearScrollTerminal extends Terminal {
  _ClearScrollTerminal() : super(maxLines: 5000);

  @override
  void eraseDisplay() {
    if (!buffer.isAltBuffer) {
      final n = viewHeight;
      for (var i = 0; i < n; i++) {
        buffer.index();
      }
    }
    buffer.eraseDisplay();
    buffer.setCursor(0, 0);
  }
}

class _LiveStreamRow extends StatelessWidget {
  final ValueListenable<_LiveFrame> frame;
  final bool running;
  final bool compacting;
  final String? startedAt;
  final bool hasVisibleAction;
  final String? compactionDetail;
  final String agentId;
  final int steps;

  /// Phone: the dock above the composer already shows the working mascot.
  final bool dockActive;

  /// Desktop draws the streamed answer as a chat message.
  final Widget Function(String text)? message;

  const _LiveStreamRow({
    this.message,
    super.key,
    required this.frame,
    required this.running,
    required this.compacting,
    required this.startedAt,
    required this.hasVisibleAction,
    required this.compactionDetail,
    this.agentId = 'snippet',
    this.steps = 0,
    this.dockActive = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_LiveFrame>(
      valueListenable: frame,
      builder: (context, value, _) {
        final children = <Widget>[];
        if (value.visible && value.text.trim().isNotEmpty) {
          children.add(Padding(
            key: const ValueKey('live-text'),
            padding: EdgeInsets.only(bottom: S.s8),
            child: message?.call(value.text.trim()) ??
                Bubble(
                  mine: false,
                  text: value.text.trim(),
                  selectable: false,
                ),
          ));
        }
        if (compacting) {
          children.addAll([
            SizedBox(height: S.of(10)),
            _CompactingStatus(
              startedAt: startedAt,
              detail: compactionDetail,
              agentId: agentId,
            ),
          ]);
        } else if (running && !dockActive) {
          children.addAll([
            SizedBox(height: S.of(10)),
            _ChurningStatus(
              startedAt: startedAt,
              thinking: hasVisibleAction ? '' : value.thinking,
              agentId: agentId,
              steps: steps,
            ),
          ]);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      },
    );
  }
}

class _LiveFrame {
  final String text;
  final String thinking;
  final bool visible;
  const _LiveFrame({this.text = '', this.thinking = '', this.visible = false});
}

class _LiveTerm {
  _LiveTerm(this.id, {required this.title}) : terminal = _ClearScrollTerminal();
  final String id;
  String title;
  final Terminal terminal;
  int cols = 80;
  int rows = 24;
  bool alive = false;
  bool live = false;

  /// Was alive and exited; `!alive && !ended` is a shell still starting.
  bool ended = false;
}

class TerminalInfo {
  const TerminalInfo({
    required this.id,
    required this.title,
    required this.alive,
    required this.live,
  });

  final String id;
  final String title;
  final bool alive;
  final bool live;
}

class TerminalHost {
  TerminalHost({
    required this.terms,
    required this.focus,
    required this.buildView,
    required void Function(String id) onFocus,
    required void Function() onRequestNew,
    required void Function(String id) onRequestClose,
    this.attached = true,
  })  : _focus = onFocus,
        _new = onRequestNew,
        _close = onRequestClose;

  final List<TerminalInfo> terms;
  final int focus;

  /// Whether typing reaches the session's shells.
  final bool attached;
  final Widget Function(String id, {required bool mobileKeys}) buildView;

  final void Function(String id) _focus;
  final void Function() _new;
  final void Function(String id) _close;

  void focusTerm(String id) => _focus(id);
  void newTerminal() => _new();
  void closeTerm(String id) => _close(id);

  String? get activeId {
    if (terms.isEmpty) return null;
    final i = focus >= 0 && focus < terms.length ? focus : 0;
    return terms[i].id;
  }

  TerminalInfo? get active {
    final id = activeId;
    if (id == null) return null;
    for (final t in terms) {
      if (t.id == id) return t;
    }
    return null;
  }
}

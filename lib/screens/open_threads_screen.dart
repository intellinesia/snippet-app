import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../mobile_kit.dart';
import '../models.dart';
import '../mochi.dart';
import '../notification_conversation.dart';
import '../open_threads/open_thread.dart';
import '../open_threads/open_thread_sheets.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../swr.dart' show DeviceEventHub;
import '../theme.dart';
import '../widgets.dart';
import 'agent_messaging.dart' show openAgentThread;
import 'mobile_home/agents_home.dart' show TextLink;
import 'phone_agent_page.dart' show openPhoneAgentProfile;
import 'tasks/task_common.dart' show openTaskDetail;

const _deskMeasure = 860.0;
const _activeStates = ['asked', 'open', 'tasked'];
const _closedStates = ['dropped', 'dormant'];

const openThreadsSubtitle = 'Loose ends agents are still tracking.';
const openThreadsEmptyBody =
    'When an agent says it will get back to you, or you track one of your '
    'messages, it shows up here until it is settled.';

/// The plain phone label: Needs you, Waiting, or `Checking <when>`. Closed
/// states keep their own word.
String openThreadLabel(OpenThread t, DateTime now) {
  final when = openThreadWhen(t.nextTime, now);
  return switch (t.state) {
    'asked' => 'Needs you',
    'open' => when.isEmpty ? 'Waiting' : 'Checking $when',
    'tasked' => 'Waiting',
    'dropped' => 'Dropped',
    'dormant' => 'Dormant',
    'done' => 'Done',
    _ => 'Waiting',
  };
}

const _stateTitles = {
  'asked': 'Asked',
  'open': 'Open',
  'tasked': 'In a task',
  'dropped': 'Dropped',
  'dormant': 'Dormant',
};

/// The active tally the Open threads screen shows: rows actually listed.
/// The home row uses this too so both agree.
Future<int> openThreadsActiveCount(DaemonClient client,
    {String? owner, String? threadId}) async {
  final seen = <String>{};
  var tally = 0;
  var more = false;
  for (final s in _activeStates) {
    final page = await client.openThreads(
        owner: owner, threadId: threadId, state: s, limit: 100);
    tally = page.counts.total;
    more = more || page.nextCursor != null;
    for (final i in page.items) {
      seen.add(i.id);
    }
  }
  return more && tally > seen.length ? tally : seen.length;
}

class _Bucket {
  List<OpenThread> items = [];
  String? cursor;
  bool loadingMore = false;
}

/// Loose ends the daemon is tracking: what the user left open with agents,
/// what has been asked back, and what already became a task.
class OpenThreadsScreen extends StatefulWidget {
  const OpenThreadsScreen({
    super.key,
    required this.client,
    this.owner,
    this.threadId,
    this.onBack,
    this.tab = false,
  });

  final DaemonClient client;

  /// Starts filtered to one agent or one group thread.
  final String? owner;
  final String? threadId;
  final VoidCallback? onBack;

  /// Shown as a desktop workspace tab.
  final bool tab;

  @override
  State<OpenThreadsScreen> createState() => OpenThreadsScreenState();
}

class OpenThreadsScreenState extends State<OpenThreadsScreen> {
  final _buckets = <String, _Bucket>{};
  final _pending = <String>{};
  final _keys = RequestKeys();
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _debounce;
  int _gen = 0;

  late String? _owner = widget.owner;
  late String? _thread = widget.threadId;
  bool _closed = false;
  bool _loaded = false;
  Object? _error;
  OpenThreadCounts _counts = const OpenThreadCounts();
  List<CoordinationAgent> _agents = const [];
  List<GroupSummary> _groups = const [];

  @override
  void initState() {
    super.initState();
    _load();
    widget.client
        .coordinationAgents()
        .then((a) => mounted ? setState(() => _agents = a) : null)
        .catchError((_) {});
    widget.client
        .groups()
        .then((g) => mounted ? setState(() => _groups = g) : null)
        .catchError((_) {});
    _events = widget.client.deviceEvents.stream.listen((event) {
      final kind = event['kind'];
      if (kind == 'open_thread' || kind == DeviceEventHub.reconnected) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), _load);
      }
    });
  }

  @override
  void dispose() {
    _events?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  List<String> get _states => _closed ? _closedStates : _activeStates;

  Future<OpenThreadPage> _loadBucket(
      String state, int wanted, String? owner, String? threadId) async {
    final items = <OpenThread>[];
    final seen = <String>{};
    String? cursor;
    OpenThreadCounts counts = const OpenThreadCounts();
    var first = true;
    while (items.length < wanted) {
      final remaining = wanted - items.length;
      final page = await widget.client.openThreads(
        owner: owner,
        threadId: threadId,
        state: state,
        cursor: cursor,
        limit: remaining.clamp(1, 100),
      );
      if (first) {
        counts = page.counts;
        first = false;
      }
      for (final item in page.items) {
        if (seen.add(item.id)) items.add(item);
      }
      cursor = page.nextCursor;
      if (page.items.isEmpty || cursor == null) break;
    }
    return OpenThreadPage(items: items, nextCursor: cursor, counts: counts);
  }

  Future<void> _load() async {
    final gen = ++_gen;
    final states = _states;
    final owner = _owner;
    final threadId = _thread;
    final wanted = {
      for (final s in states)
        s: (_buckets[s]?.items.length ?? 0) < 50
            ? 50
            : _buckets[s]!.items.length,
    };
    try {
      final pages = await Future.wait([
        for (final s in states) _loadBucket(s, wanted[s]!, owner, threadId),
      ]);
      if (!mounted || gen != _gen) return;
      setState(() {
        for (final (i, s) in states.indexed) {
          final b = _buckets.putIfAbsent(s, _Bucket.new);
          b.items = pages[i].items;
          b.cursor = pages[i].nextCursor;
        }
        _counts = pages.first.counts;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() => _error = e);
    }
  }

  void _setFilter({String? owner, String? thread, bool? closed}) {
    setState(() {
      _owner = owner ?? _owner;
      _thread = thread ?? _thread;
      if (closed != null) _closed = closed;
      _buckets.clear();
      _loaded = false;
    });
    _load();
  }

  void _clearScope({bool owner = false, bool thread = false}) {
    setState(() {
      if (owner) _owner = null;
      if (thread) _thread = null;
      _buckets.clear();
      _loaded = false;
    });
    _load();
  }

  Future<void> _more(String state) async {
    final b = _buckets[state];
    if (b == null || b.cursor == null || b.loadingMore) return;
    setState(() => b.loadingMore = true);
    try {
      final page = await widget.client.openThreads(
          owner: _owner,
          threadId: _thread,
          state: state,
          cursor: b.cursor,
          limit: 50);
      if (!mounted) return;
      setState(() {
        final seen = {for (final t in b.items) t.id};
        b.items = [
          ...b.items,
          for (final t in page.items)
            if (!seen.contains(t.id)) t
        ];
        b.cursor = page.nextCursor;
        b.loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => b.loadingMore = false);
      toast(context, '$e', danger: true);
    }
  }

  void _replace(OpenThread next) {
    setState(() {
      for (final b in _buckets.values) {
        b.items.removeWhere((t) => t.id == next.id);
      }
      final home = _buckets[next.state];
      if (home != null) home.items.insert(0, next);
    });
  }

  String _name(String id) {
    for (final a in _agents) {
      if (a.id == id) return a.humanShortName;
    }
    return agentIdTitle(id);
  }

  Future<void> _act(OpenThread t, String action) async {
    if (_pending.contains(t.id)) return;
    final input = await collectActionInput(context, action, t.title);
    if (input == null || !mounted) return;
    final sig = '$action|${t.version}|${t.cycle}|${input.toString()}';
    final key = _keys.take(t.id, sig);
    setState(() => _pending.add(t.id));
    try {
      final next = await widget.client.decideOpenThread(t.id,
          action: action,
          version: t.version,
          cycle: t.cycle,
          requestKey: key,
          until: input['until'],
          title: input['title'],
          reason: input['reason']);
      _keys.settle(t.id);
      if (mounted) _replace(next);
    } on OpenThreadConflict catch (c) {
      _keys.settle(t.id);
      if (mounted) {
        if (c.item != null) _replace(c.item!);
        toast(context, 'Changed since you looked. Showing the latest.');
      }
    } catch (e) {
      if (!isTransientFailure(e)) _keys.settle(t.id);
      if (mounted) {
        toast(
            context,
            isTransientFailure(e)
                ? 'No answer yet. Try again to retry safely.'
                : '$e',
            danger: true);
      }
    } finally {
      if (mounted) setState(() => _pending.remove(t.id));
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), _load);
  }

  Future<void> _openOrigin(OpenThread t) async {
    final tid = t.threadId;
    final focus = t.originMessage;
    if (tid != null) {
      final ok = await openNotificationConversation(context, widget.client, tid,
          focusEventId: focus, directViaProfile: kMobile);
      if (!ok && mounted) toast(context, "Can't open that conversation");
      return;
    }
    if (kMobile) {
      unawaited(openPhoneAgentProfile(context, widget.client, t.owner,
          openChat: true, focusEventId: focus));
    } else {
      openAgentThread(context,
          client: widget.client,
          agentId: t.owner,
          agentName: _name(t.owner),
          focusEventId: focus);
    }
  }

  void _openTask(OpenThread t) =>
      openTaskDetail(context, widget.client, t.taskId!);

  List<String> _actionsFor(OpenThread t) => [
        for (final a in const ['do', 'later', 'drop', 'revive', 'edit'])
          if (t.can(a)) a
      ];

  Future<void> _rowSheet(OpenThread t) => showAppSheet<void>(
        context,
        title: t.title.isEmpty ? 'Open thread' : t.title,
        subtitle: _name(t.owner),
        child: Builder(
          builder: (sheet) {
            void run(VoidCallback f) {
              Navigator.pop(sheet);
              f();
            }

            return MkGroup(flush: true, children: [
              for (final a in _actionsFor(t))
                MkGroupRow(
                    icon: actionIcons[a],
                    label: actionLabels[a]!,
                    destructive: a == 'drop',
                    chevron: false,
                    onTap: () => run(() => unawaited(_act(t, a)))),
              if (t.originMessage != null || t.threadId != null)
                MkGroupRow(
                    icon: 'chat',
                    label: 'Go to message',
                    chevron: false,
                    onTap: () => run(() => unawaited(_openOrigin(t)))),
              if (t.taskId != null)
                MkGroupRow(
                    icon: 'task',
                    label: 'Open task',
                    chevron: false,
                    onTap: () => run(() => _openTask(t))),
            ]);
          },
        ),
      );

  String _line(OpenThread t, DateTime now, {bool withOwner = true}) {
    final when = openThreadWhen(t.nextTime, now);
    final parts = <String>[
      if (withOwner) _name(t.owner),
      if (kMobile)
        openThreadLabel(t, now)
      else
        switch (t.state) {
          'asked' => when.isEmpty ? 'Asked you' : 'Chase due $when',
          'open' => when.isEmpty ? 'Waiting' : 'Check $when',
          'tasked' => 'In a task',
          'dropped' => 'Dropped',
          'dormant' => 'Dormant',
          _ => t.state,
        },
      if (t.parkReason != null) parkText(t.parkReason!),
    ];
    return parts.join(' · ');
  }

  Widget _row(OpenThread t, DateTime now, {required bool last}) {
    final busy = _pending.contains(t.id);
    final title = t.title.isEmpty ? 'Untitled' : t.title;
    final face = AgentMochi(t.owner, size: 34);
    if (kMobile) {
      final sent = DateTime.tryParse(t.askedAt ?? t.queuedAt ?? '');
      final time =
          sent == null ? '' : relativeTime(sent.millisecondsSinceEpoch ~/ 1000);
      // The model carries no message text, only ids; the wake line fills the
      // snippet slot.
      final line = _line(t, now, withOwner: false);
      return Opacity(
        opacity: busy ? 0.5 : 1,
        child: TapDetector(
          key: ValueKey('open-thread-${t.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : () => unawaited(_openOrigin(t)),
          // Actions, drop included, stay one long press away.
          onLongPress: busy ? null : () => _rowSheet(t),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding:
                  EdgeInsets.fromLTRB(20 - (kTapTarget - 36) / 2, 8, 20, 8),
              child: Row(children: [
                // The face is its own tap target: the agent's profile.
                Semantics(
                  button: true,
                  label: '${_name(t.owner)} profile',
                  child: TapDetector(
                    key: ValueKey('open-thread-face-${t.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(
                        openPhoneAgentProfile(context, widget.client, t.owner)),
                    child: SizedBox(
                        width: kTapTarget,
                        height: kTapTarget,
                        child: Center(child: face)),
                  ),
                ),
                SizedBox(width: 14 - (kTapTarget - 36) / 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_name(t.owner),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(12, color: AppColors.fg3)),
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(16, height: 1.3, color: AppColors.fg1)),
                      if (line.isNotEmpty)
                        Text(line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                sans(13.5, height: 1.35, color: AppColors.fg3)),
                    ],
                  ),
                ),
                if (busy || time.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  busy
                      ? Spinner(size: 16)
                      : Text(time, style: sans(12, color: AppColors.fg3)),
                ],
              ]),
            ),
          ),
        ),
      );
    }
    final acts = _actionsFor(t);
    return Opacity(
      opacity: busy ? 0.5 : 1,
      child: Container(
        key: ValueKey('open-thread-${t.id}'),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(bottom: BorderSide(color: AppColors.border, width: 0.5)),
        ),
        child: Row(children: [
          face,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(14,
                        weight: FontWeight.w500, color: AppColors.fg1)),
                const SizedBox(height: 2),
                Text(_line(t, now),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12.5, color: AppColors.fg3)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (t.originMessage != null || t.threadId != null)
            Btn('Message',
                small: true,
                variant: BtnVariant.ghost,
                onTap: busy ? null : () => unawaited(_openOrigin(t))),
          if (t.taskId != null)
            Btn('Task',
                small: true,
                variant: BtnVariant.ghost,
                onTap: busy ? null : () => _openTask(t)),
          for (final a in acts) ...[
            const SizedBox(width: 6),
            Btn(actionLabels[a]!,
                small: true,
                variant: a == 'do' ? BtnVariant.primary : BtnVariant.secondary,
                onTap: busy ? null : () => unawaited(_act(t, a))),
          ],
        ]),
      ),
    );
  }

  Widget _scope() {
    String? groupTitle() {
      for (final g in _groups) {
        if (_thread == g.id) {
          return g.title.trim().isEmpty ? 'Group' : g.title.trim();
        }
      }
      return _thread == null ? null : 'Group';
    }

    Widget chip(String label, bool on, VoidCallback pick, VoidCallback clear) =>
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: on ? clear : pick,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: MK.filterHitV),
              child: Container(
                height: MK.chipH,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? AppColors.fg1 : AppColors.surface2,
                  borderRadius: BorderRadius.circular(MK.chipRadius),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label,
                      style: sans(MK.chipLabel,
                          weight: W.label,
                          color: on ? MK.onPrimary : AppColors.fg2)),
                  const SizedBox(width: 6),
                  AppIcon(on ? 'x' : 'chevron-down',
                      size: 13, color: on ? MK.onPrimary : AppColors.fg3),
                ]),
              ),
            ),
          ),
        );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: kMobile ? MK.filterPad : const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(children: [
        Builder(
          builder: (ctx) => chip(
            _owner == null ? 'Agent' : _name(_owner!),
            _owner != null,
            () async {
              final picked =
                  await showAppMenu<String>(ctx, anchor: ctx, items: [
                appMenuHeading<String>('Agent'),
                for (final a in _agents)
                  appMenuItem(
                      value: a.id, label: a.humanShortName, icon: 'agent'),
              ]);
              if (picked != null) _setFilter(owner: picked);
            },
            () => _clearScope(owner: true),
          ),
        ),
        Builder(
          builder: (ctx) => chip(
            groupTitle() ?? 'Group',
            _thread != null,
            () async {
              final picked =
                  await showAppMenu<String>(ctx, anchor: ctx, items: [
                appMenuHeading<String>('Group'),
                for (final g in _groups)
                  appMenuItem(
                      value: g.id,
                      label: g.title.trim().isEmpty ? 'Group' : g.title,
                      icon: 'users'),
              ]);
              if (picked != null) _setFilter(thread: picked);
            },
            () => _clearScope(thread: true),
          ),
        ),
      ]),
    );
  }

  // Rows on screen win; the server tally only covers pages not yet loaded.
  int _activeCount() {
    var rows = 0;
    var more = false;
    for (final s in _activeStates) {
      final b = _buckets[s];
      rows += b?.items.length ?? 0;
      more = more || b?.cursor != null;
    }
    return more && _counts.total > rows ? _counts.total : rows;
  }

  Widget _filters() => MkFilterGroup<bool>(
        options: [
          MkFilter(false, 'Active', count: _closed ? null : _activeCount()),
          const MkFilter(true, 'Closed'),
        ],
        selected: _closed,
        onSelect: (v) => v == _closed ? null : _setFilter(closed: v),
      );

  List<Widget> _sections() {
    final now = DateTime.now();
    final out = <Widget>[];
    for (final s in _states) {
      final b = _buckets[s];
      if (b == null || b.items.isEmpty) continue;
      if (kMobile) {
        out.add(MkIndexLabel(_stateTitles[s]!));
        for (final t in b.items) {
          out.add(_row(t, now, last: false));
        }
      } else {
        out.add(MkSection(_stateTitles[s]!));
        out.add(MkList(children: [
          for (final (i, t) in b.items.indexed)
            _row(t, now, last: i == b.items.length - 1),
        ]));
      }
      if (b.cursor != null) {
        out.add(TextLink('Show more', () => unawaited(_more(s)),
            key: ValueKey('open-more-$s')));
      }
    }
    return out;
  }

  Widget _body() {
    if (!_loaded && _error == null) {
      return const SizedBox(height: 320, child: ListSkeleton());
    }
    final sections = _sections();
    if (_error != null && sections.isEmpty) {
      return SizedBox(
        height: 360,
        child: EmptyState(
          icon: 'alert-circle',
          title: "Couldn't load open threads",
          body: '$_error',
          action: Btn('Retry', onTap: _load),
        ),
      );
    }
    if (sections.isEmpty && kMobile) {
      return EmptyState(
        key: const ValueKey('open-threads-empty'),
        icon: 'check-circle',
        title: _closed ? 'Nothing closed here' : 'Nothing open',
        body: _closed
            ? 'Dropped and dormant threads show here.'
            : openThreadsEmptyBody,
      );
    }
    if (sections.isEmpty) {
      return SizedBox(
        height: 360,
        child: EmptyState(
          icon: 'check-circle',
          title: _closed ? 'Nothing closed here' : 'Nothing left open',
          body: _closed
              ? 'Dropped and dormant threads show here.'
              : 'Hold one of your messages to track it here.',
        ),
      );
    }
    return Column(children: sections);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    const title = 'Open threads';
    if (kMobile) {
      final page = MkPage(
        title: title,
        onBack: widget.onBack,
        filters:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(kAndroidLook ? 16 : 20, 0, 20, 4),
            child: Text(openThreadsSubtitle,
                key: const ValueKey('open-threads-subtitle'),
                style: mkRowSub()),
          ),
          _filters(),
          _scope()
        ]),
        onRefresh: _load,
        bottomClearance: false,
        slivers: [
          if (_loaded && _buckets.values.every((b) => b.items.isEmpty))
            MkFillEmpty(child: _body())
          else
            SliverToBoxAdapter(child: _body()),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      );
      return Material(color: AppColors.bg, child: CardGroupScope(child: page));
    }
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _deskMeasure),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: sans(16,
                            weight: FontWeight.w600, color: AppColors.fg1)),
                    const SizedBox(height: 4),
                    Text(
                        'What you left open with your agents, and what they chased back.',
                        style: sans(12.5, color: AppColors.fg3)),
                  ]),
            ),
            Align(alignment: Alignment.centerLeft, child: _filters()),
            _scope(),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _body(),
            ),
          ]),
        ),
      ),
    ]);
  }
}

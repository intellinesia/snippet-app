import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/agent_cluster.dart' show GroupGlyph;
import '../api.dart';
import '../desk/desk_confirm.dart';
import '../desk/desk_lines.dart' show DeskAct, DeskLineNote;
import '../mobile_kit.dart';
import '../models.dart';
import '../mochi.dart';
import '../notification_conversation.dart';
import '../open_threads/open_thread.dart';
import '../open_threads/open_thread_sheets.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../swr.dart' show DeviceEventHub;
import '../theme.dart';
import '../widgets.dart';
import 'agent_messaging.dart' show openAgentThread;
import 'mobile_home/agents_home.dart' show TextLink, agentFace;
import 'mobile_home/collapsing_root.dart';
import 'phone_agent_page.dart' show openPhoneAgentChat;
import 'tasks/task_common.dart' show openTaskDetail;

const _deskMeasure = 860.0;
const _activeStates = ['asked', 'open', 'tasked'];
const _closedStates = ['done', 'dropped', 'dormant'];

/// What the phone calls this list, on Home and on the page itself.
const openThreadsTitle = 'Follow-ups';
const openThreadsSubtitle = 'What your agents will get back to you on.';
const openThreadsEmptyBody =
    'When an agent says it will get back to you, or you track one of your '
    'messages, it shows up here until it is settled.';

String _waitingLabel(OpenThread t, DateTime now, {required bool mobile}) {
  if (t.phase == 'checking') return 'With your agent';
  if (t.phase == 'waiting_evidence') return 'Waiting for an update';
  final notBefore = t.notBefore;
  if (notBefore != null) {
    if (notBefore.isAfter(now)) {
      return 'Not before ${openThreadWhen(notBefore, now)}';
    }
    return 'Waiting';
  }
  final when = openThreadWhen(t.nextTime, now);
  if (when.isEmpty) return 'Waiting';
  return mobile ? 'Checks back $when' : 'Check $when';
}

String openThreadLabel(OpenThread t, DateTime now) {
  return switch (t.state) {
    'asked' => 'Needs you',
    'open' => _waitingLabel(t, now, mobile: true),
    'tasked' => _linkedTaskLabel(t),
    'dropped' => 'Dropped',
    'dormant' => 'Dormant',
    'done' => 'Done',
    _ => 'Waiting',
  };
}

String _linkedTaskLabel(OpenThread item) {
  if (item.taskId == null) return 'Task unavailable';
  return TaskStatus.values
          .where((status) => status.wire == item.taskStatus)
          .firstOrNull
          ?.label ??
      'In a task';
}

const _stateTitles = {
  'asked': 'Needs you',
  'open': 'Waiting',
  'tasked': 'In a task',
  'done': 'Done',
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

  /// Desktop: the last Show more did not load.
  bool moreFailed = false;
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

  /// Phone only: which active rows show (all, needs you, or waiting).
  String? _only;
  bool _loaded = false;
  Object? _error;
  OpenThreadCounts _counts = const OpenThreadCounts();
  List<CoordinationAgent> _agents = const [];
  List<GroupSummary> _groups = const [];
  Future<List<DirectThreadSummary>>? _directs;

  @override
  void initState() {
    super.initState();
    _load();
    _loadNames();
    _events = widget.client.deviceEvents.stream.listen((event) {
      final kind = event['kind'];
      final coordination = event['event'];
      final eventType = coordination is Map ? coordination['event_type'] : null;
      final payload = coordination is Map ? coordination['payload'] : null;
      final taskChanged = kind == 'coordination_event' &&
          const {
            'task.state_updated',
            'task.updated',
            'task.in_review',
            'task.reported',
            'task.report_superseded',
            'task.verdict',
          }.contains(eventType) &&
          payload is Map &&
          _buckets['tasked']?.items.any(
                  (item) => item.taskId == payload['task_id']) ==
              true;
      if (kind == 'open_thread' ||
          taskChanged ||
          kind == DeviceEventHub.reconnected) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), _load);
      }
    });
  }

  bool _agentsFailed = false;
  bool _groupsFailed = false;

  void _loadNames() {
    widget.client.coordinationAgents().then((a) {
      if (!mounted) return;
      setState(() {
        _agents = a;
        _agentsFailed = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _agentsFailed = true);
    });
    widget.client.groups().then((g) {
      if (!mounted) return;
      setState(() {
        _groups = g;
        _groupsFailed = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _groupsFailed = true);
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
      _prepareChats(pages.expand((p) => p.items));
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
    setState(() {
      b.loadingMore = true;
      b.moreFailed = false;
    });
    try {
      final page = await widget.client.openThreads(
          owner: _owner,
          threadId: _thread,
          state: state,
          cursor: b.cursor,
          limit: 50);
      if (!mounted) return;
      _prepareChats(page.items);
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
      setState(() {
        b.loadingMore = false;
        b.moreFailed = !kMobile;
      });
      if (kMobile) toast(context, thrownText(e), danger: true);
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
    if (!kMobile && _agentsFailed && id != 'lead') return 'Owner unavailable';
    return agentIdTitle(id);
  }

  /// The thread changed under a decision: shows what it is now and sends the
  /// same answer again only if the user still wants it.
  Future<void> _askAgain(
      OpenThread latest, String action, Map<String, String> input) async {
    final name = latest.title.isEmpty ? 'Open thread' : latest.title;
    final yes = await confirmDesk(context,
        title: 'This thread changed since you looked',
        body: action == 'edit'
            ? 'It is now called \u201c$name\u201d. '
                'Your title is \u201c${input['title']}\u201d.'
            : '\u201c$name\u201d is now in '
                '${_stateTitles[latest.state] ?? 'another list'}.',
        keep: 'Keep the latest',
        act: action == 'edit' ? 'Use my title' : actionLabels[action]!);
    if (yes && mounted) await _act(latest, action, answer: input);
  }

  Future<void> _act(OpenThread t, String action,
      {Map<String, String>? answer}) async {
    if (_pending.contains(t.id)) return;
    final input =
        answer ?? await collectActionInput(context, action, t.title);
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
        final latest = c.item;
        if (latest != null) _replace(latest);
        if (!kMobile && latest != null && latest.can(action)) {
          _pending.remove(t.id);
          await _askAgain(latest, action, input);
          if (!mounted) return;
        } else {
          toast(context, 'Changed since you looked. Showing the latest.');
        }
      }
    } catch (e) {
      if (!isTransientFailure(e)) _keys.settle(t.id);
      if (mounted) {
        toast(
            context,
            isTransientFailure(e)
                ? 'No answer yet. Try again to retry safely.'
                : thrownText(e),
            danger: true);
      }
    } finally {
      if (mounted) setState(() => _pending.remove(t.id));
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), _load);
  }

  // Resolve opaque DM ids while the list is visible. The follow-up owner
  // isn't necessarily the agent who sent the question.
  void _prepareChats(Iterable<OpenThread> items) {
    if (!kMobile || _directs != null) return;
    bool direct(String? id) => id != null && !id.startsWith('group:');
    if (items.any((t) => direct(t.threadId) || direct(t.askedThread))) {
      _directs = widget.client.directThreads().catchError(
          (Object _) => const <DirectThreadSummary>[]);
    }
  }

  Future<bool> _openConversation(String id, String? focus) =>
      openNotificationConversation(context, widget.client, id,
          focusEventId: focus,
          directViaProfile: kMobile,
          knownGroups: kMobile ? _groups : const [],
          knownAgents: _agents,
          knownDirects: _directs);

  Future<void> _openOrigin(OpenThread t) async {
    final tid = t.threadId;
    final focus = t.originMessage;
    if (tid != null) {
      final ok = await _openConversation(tid, focus);
      if (!ok && mounted) toast(context, "Can't open that conversation");
      return;
    }
    if (kMobile) {
      unawaited(openPhoneAgentChat(context, widget.client, t.owner,
          focusEventId: focus, knownAgents: _agents));
    } else {
      openAgentThread(context,
          client: widget.client,
          agentId: t.owner,
          agentName: _name(t.owner),
          focusEventId: focus);
    }
  }

  Future<void> _openQuestion(OpenThread item) async {
    final thread = item.questionThread;
    final event = item.askedMessage;
    if (event == null) {
      await _openOrigin(item);
    } else if (thread != null) {
      try {
        if (await _openConversation(thread, event)) {
          return;
        }
      } catch (_) {
        // The original message is not a substitute for the unanswered ask.
      }
      if (mounted) toast(context, "Can't open that question");
    } else if (kMobile) {
      await openPhoneAgentChat(context, widget.client, item.owner,
          focusEventId: event, knownAgents: _agents);
    } else {
      openAgentThread(context,
          client: widget.client,
          agentId: item.owner,
          agentName: _name(item.owner),
          focusEventId: event);
    }
  }

  void _openPrimary(OpenThread item) {
    if (item.state == 'tasked' && item.taskId != null) {
      _openTask(item);
    } else if (item.state == 'asked') {
      unawaited(_openQuestion(item));
    } else {
      unawaited(_openOrigin(item));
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
                    label: 'Go to original message',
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

  String _line(OpenThread t, DateTime now) {
    final when = openThreadWhen(t.nextTime, now);
    final parts = <String>[
      _name(t.owner),
      if (kMobile)
        openThreadLabel(t, now)
      else
        switch (t.state) {
          'asked' => when.isEmpty ? 'Asked you' : 'Next reminder $when',
          'open' => _waitingLabel(t, now, mobile: false),
          'done' => 'Done',
          'tasked' => _linkedTaskLabel(t),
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
    final meta = _line(t, now);
    final detail = t.state == 'tasked' ? t.taskBlocker : null;
    if (kMobile) {
      // The same row as Home: face, title, then who and where it stands.
      final asked = t.state == 'asked';
      return Opacity(
        opacity: busy ? 0.5 : 1,
        child: MkIndexRow(
          key: ValueKey('open-thread-${t.id}'),
          leading: agentFace(t.owner, 36),
          title: title,
          meta: meta,
          semanticLabel: [title, meta, if (detail != null) detail].join('. '),
          trailing: busy
              ? Spinner(size: 16)
              : asked
                  ? const MkStateMark(MkState.needsYou, size: 20)
                  : null,
          detail: detail,
          onTap: busy ? null : () => _openPrimary(t),
          // Actions, drop included, stay one long press away.
          onLongPress: busy ? null : () => _rowSheet(t),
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
            child: TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : () => _openPrimary(t),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14,
                          weight: FontWeight.w500, color: AppColors.fg1)),
                  const SizedBox(height: 2),
                  Text(meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12.5, color: AppColors.fg3)),
                  if (detail != null)
                    Text(detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12.5, color: AppColors.fg3)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (t.state == 'asked' && t.askedMessage != null)
            Btn('Question',
                small: true,
                variant: BtnVariant.ghost,
                onTap: busy ? null : () => unawaited(_openQuestion(t)))
          else if (t.originMessage != null || t.threadId != null)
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
        if (!kMobile || _owner != null)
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
                        value: a.id,
                        label: a.humanShortName,
                        icon: 'agent',
                        leading: AgentMochi(a.id, size: 28)),
                ]);
                if (picked != null) _setFilter(owner: picked);
              },
              () => _clearScope(owner: true),
            ),
          ),
        if (!kMobile || _thread != null)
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
                        icon: 'users',
                        leading: GroupGlyph(
                            size: 28,
                            ids: g.faceIds,
                            count: g.members.length)),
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

  /// The phone page, built like the Agents pages: a compact header with
  /// glass actions over the rounded sheet, one row of filter chips, then the
  /// rows in their sections.
  Widget _phone(BuildContext context) {
    final a = kAndroidLook;
    final asked = _buckets['asked']?.items.length ?? 0;
    final view = _closed ? 'closed' : (_only ?? 'all');
    void pick(String v) {
      if (v == view) return;
      if (v == 'closed' || _closed) {
        _only = v == 'closed' || v == 'all' ? null : v;
        _setFilter(closed: v == 'closed');
      } else {
        setState(() => _only = v == 'all' ? null : v);
      }
    }

    final canScope = _agents.length > 1 || _groups.isNotEmpty;
    final chips = MkFilterGroup<String>(
      padding: MK.filterPad,
      options: [
        MkFilter('all', 'All', count: _closed ? null : _activeCount()),
        MkFilter('asked', 'Needs you', count: asked == 0 ? null : asked),
        const MkFilter('waiting', 'Waiting'),
        const MkFilter('closed', 'Closed'),
      ],
      selected: view,
      onSelect: pick,
    );
    final sections = _loaded || _error != null ? _sections() : <Widget>[];
    final scoped = _owner != null || _thread != null;
    Widget? empty;
    if (!_loaded && _error == null) {
      empty = const Center(child: DelayedSpinner(size: 20));
    } else if (_error != null && sections.isEmpty) {
      empty = MkIndexEmpty(
          mood: EmptyMood.error,
          title: "Couldn't load follow-ups",
          body: 'Check that your computer is on, then try again.',
          actionLabel: 'Retry',
          onAction: _load);
    } else if (sections.isEmpty) {
      empty = KeyedSubtree(
        key: const ValueKey('open-threads-empty'),
        child: MkIndexEmpty(
          title: switch (view) {
            'closed' => 'Nothing closed here',
            'asked' => 'Nothing needs you',
            'waiting' => 'Nothing waiting',
            _ => 'No follow-ups',
          },
          body: view == 'closed'
              ? 'Completed, dropped and dormant follow-ups show here.'
              : openThreadsEmptyBody,
          actionLabel: scoped ? 'Clear filter' : null,
          onAction: scoped
              ? () => _clearScope(owner: true, thread: true)
              : null,
        ),
      );
    }
    final page = CollapsingRoot(
      title: openThreadsTitle,
      leading: MkIconButton(
          icon: a ? 'arrow-left' : 'chevron-left',
          label: 'Back',
          onTap: widget.onBack ?? () => Navigator.maybePop(context)),
      actions: [
        if (canScope)
          Builder(
            builder: (ctx) => MkIconButton(
                key: const ValueKey('open-threads-scope'),
                icon: 'sliders-horizontal',
                label: 'Filter by agent',
                bare: !a,
                onTap: () async {
                  final picked = await showAppMenu<String>(ctx,
                      anchor: ctx,
                      title: 'Filter by',
                      items: [
                    appMenuHeading<String>('Agent'),
                    for (final ag in _agents)
                      appMenuItem(
                          selected: ag.id == _owner,
                          value: 'a:${ag.id}',
                          label: ag.humanShortName,
                          icon: 'agent',
                          leading: AgentMochi(ag.id, size: 28)),
                    if (_groups.isNotEmpty) ...[
                      appMenuHeading<String>('Group'),
                      for (final g in _groups)
                        appMenuItem(
                            selected: g.id == _thread,
                            value: 'g:${g.id}',
                            label: g.title.trim().isEmpty ? 'Group' : g.title,
                            icon: 'users',
                            leading: GroupGlyph(
                                size: 28,
                                ids: g.faceIds,
                                count: g.members.length)),
                    ],
                  ]);
                  if (picked == null) return;
                  final id = picked.substring(2);
                  if (picked.startsWith('a:')) {
                    _setFilter(owner: id);
                  } else {
                    _setFilter(thread: id);
                  }
                }),
          ),
      ],
      child: MkIndexSheet(
        child: RefreshIndicator.adaptive(
          onRefresh: _load,
          child: MkScrollList(
            empty: empty,
            children: [
              chips,
              if (scoped) _scope(),
              ...sections,
            ],
          ),
        ),
      ),
    );
    // Same frame as Artifacts: the header clears the status bar, the sheet
    // runs to the bottom edge.
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(bottom: false, child: CardGroupScope(child: page)),
    );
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
      if (kMobile && !_closed && _only != null) {
        if ((_only == 'asked') != (s == 'asked')) continue;
      }
      if (kMobile) {
        out.add(MkIndexLabel(_stateTitles[s]!,
            key: ValueKey('label-${_stateTitles[s]}')));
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
      if (b.moreFailed) {
        out.add(DeskLineNote("Couldn't load more",
            action: DeskAct('Retry', onTap: () => unawaited(_more(s)))));
      } else if (b.cursor != null) {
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
          body: thrownText(_error!),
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
            ? 'Completed, dropped and dormant follow-ups show here.'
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
              ? 'Completed, dropped and dormant follow-ups show here.'
              : 'Hold one of your messages to track it here.',
        ),
      );
    }
    return Column(children: [
      if (_error != null)
        DeskLineNote("Couldn't refresh open threads",
            action: DeskAct('Retry', onTap: _load)),
      if (_agentsFailed || _groupsFailed)
        DeskLineNote(
            _agentsFailed
                ? "Couldn't load who owns these"
                : "Couldn't load your groups",
            action: DeskAct('Retry', onTap: _loadNames)),
      ...sections,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final title = kMobile ? openThreadsTitle : 'Open threads';
    if (kMobile) return _phone(context);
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

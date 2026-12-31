import '../chat/chat_faces.dart';
import '../desk/reader/picture_stack.dart' show StackItem;
import '../desk/reader/density.dart'
    show gapAroundCentred, kTranscriptSide, kTranscriptTop, kTranscriptEnd;
import '../desk/reader/artifact_stack.dart';
import '../media_views.dart' show openMedia;
import '../error_text.dart';
import '../chat/desk_reply_box.dart';
import '../desk_prefs.dart' show ChatMeasure;
import '../connection_strip.dart';
import '../plain_error.dart';
import 'agent_profile_popover.dart';
import 'dart:async';
import 'dart:convert';
import '../chat/signal_row.dart'
    show prettyModel, prettyProfile, prettyProvider, profileMeta;
import 'session_list_row.dart' show sessionNeedsYou;
import 'shell_nav.dart' show sessionBusy;

import '../motion_routes.dart';
import 'package:flutter/material.dart';
import '../chat/open_cards.dart';
import '../mobile_kit.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../chat/chat_info.dart' show showAgentInfo;
import '../chat/choices.dart';
import '../glass.dart';
import '../api.dart';
import '../chat/message_items.dart' show visibleMessageWords;
import '../composer/message_item_strip.dart';
import '../agent_directory.dart' show watchCoordinationAgents;
import '../open_threads/open_thread.dart' show RequestKeys, isTransientFailure;
import '../open_threads/track_message.dart';
import '../clock.dart';
import '../chat/stage_bar.dart';
import '../chat/draft_sink.dart';
import '../chat/stage_header.dart';
import '../chat/chat_style.dart';
import '../chat/message_body.dart';
import '../chat/reply_focus.dart';
import '../chat/quiet_marks.dart';
import '../chat/run_glass.dart' show PhoneRunTag;
import '../desk/reader/work_log.dart' show RunTag;
import '../tool_activity.dart' show ToolStep;
import '../chat/message_info.dart';
import '../chat/group_notice.dart';
import '../chat/model/classify_thread.dart';
import '../envelope.dart' show stripHarnessEnvelopes;
import '../composer/chat_composer.dart';
import '../composer/composer_attachments.dart';
import '../composer/thread_composer_kit.dart';
import '../desk/desk_list_model.dart' show deskListed, deskSessionAgents;
import '../desk/reader/reader_focus.dart';
import '../desk/reader/reader_header.dart';
import '../desk/reader/reader_bubble.dart';
import '../desk/reader/reader_search.dart';
import '../drafts.dart';
import '../session_quick_send.dart';
import '../composer/voice_note.dart';
import '../message_reactions.dart';
import '../chat/anchored_scroll.dart';
import '../chat/message_enter.dart';
import '../chat/send_flight.dart';

import '../mochi.dart';
import '../models.dart';
import '../presence.dart';
import '../panel.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../swr.dart';
import '../pull_refresh.dart';
import '../chat/decided_card.dart';
import 'agent_questions_card.dart';
import 'agent_records.dart';
import 'agent_thread_cards.dart';
import '../chat/run_head.dart';
import '../direct_notifications.dart';
import '../chat/unread_divider.dart';
import '../chat/unsend.dart';
import '../chat/unsend_action.dart';
import '../chat/chat_empty_intro.dart';
import 'agent_view_switcher.dart';
import 'live_desk_ask_card.dart';

/// Pick one agent from the directory, as an anchored DROPDOWN.
///
/// Returns null when dismissed. Shared by the composer's recipient picker and
/// the message sheet so both offer the same list, in the same order.
///
/// Lead is NOT offered. It is the coordinator, reached by opening its
/// own session, so listing it as a recipient elsewhere would be a second path to
/// the same place — and would let a message meant for a worker land on the
/// coordinator. Agents reach Lead through their own tools, not here.
Future<CoordinationAgent?> pickAgentId(
  BuildContext context,
  DaemonClient client, {
  String title = 'Select an agent',
  Set<String> exclude = const {},
  String? currentAgentId,
  BuildContext? anchor,
  BuildContext? verticalAnchor,
}) async {
  List<CoordinationAgent> agents;
  try {
    agents = await client.coordinationAgents();
  } catch (e) {
    if (context.mounted) toast(context, thrownText(e), danger: true);
    return null;
  }
  final candidates = agents
      .where((a) =>
          !exclude.contains(a.id) &&
          // Lead is reached through its own chat, not picked here.
          // Offering it would let a message aimed at a worker land on the
          // coordinator.
          !a.isLead)
      .toList();
  if (!context.mounted) return null;
  if (candidates.isEmpty) {
    toast(context, 'No agents available');
    return null;
  }
  candidates.sort((a, b) => a.displayName.compareTo(b.displayName));

  // A dropdown, the SAME control as the approval and inference pickers: an
  // anchored popover on desktop, a bottom sheet on mobile. A centered dialog
  // for a short list of destinations was heavier than the thing it replaced.
  final picked = await showAppMenu<String>(
    context,
    anchor: anchor ?? context,
    verticalAnchor: verticalAnchor,
    title: title,
    items: [
      if (!kMobile) appMenuHeading<String>(title),
      for (final a in candidates)
        appMenuRow<String>(
          value: a.id,
          icon: 'agent',
          label: a.humanName,
          description: '@${a.handle} · ${a.status}',
          selected: a.id == currentAgentId,
        ),
    ],
  );
  if (picked == null) return null;
  for (final a in candidates) {
    if (a.id == picked) return a;
  }
  return null;
}

/// Message one agent from one session.
///
/// The sheet collects only what a human can decide — who, and what to say. It
/// sends a DIRECT MESSAGE carrying this session as its origin, so the agent
/// knows which session to reply in and which session to request dispatch on.
/// Nothing here creates work: dispatching belongs to Lead.
class AgentWorkSheet extends StatefulWidget {
  const AgentWorkSheet({
    super.key,
    required this.client,
    required this.sessionId,
    this.initialAgentId,
    this.workspaceLabel,
  });

  final DaemonClient client;

  /// The durable session the work lands in.
  final String sessionId;

  /// Pre-selected agent, when the sheet was opened from that agent's row.
  final String? initialAgentId;

  /// Shown as read-only context so the user can confirm the target workspace.
  final String? workspaceLabel;

  @override
  State<AgentWorkSheet> createState() => _AgentWorkSheetState();
}

class _AgentWorkSheetState extends State<AgentWorkSheet> {
  final _message = TextEditingController();

  String? _agentId;
  String? _agentName;
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _agentId = widget.initialAgentId;
    _load();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final agents = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() {
        _loading = false;
        // Resolve a display name for a pre-selected agent; leave the choice
        // open otherwise.
        for (final a in agents) {
          if (a.id == _agentId) {
            _agentName = a.humanName;
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = thrownText(e);
        _loading = false;
      });
    }
  }

  Future<void> _chooseAgent(BuildContext anchor) async {
    final picked = await pickAgentId(context, widget.client, anchor: anchor);
    if (picked == null || !mounted) return;
    setState(() {
      _agentId = picked.id;
      _agentName = picked.humanName;
    });
  }

  Future<void> _submit() async {
    final agentId = _agentId;
    if (agentId == null) {
      setState(() => _error = 'Choose an agent');
      return;
    }
    final message = _message.text.trim();
    if (message.isEmpty) {
      setState(() => _error = 'Write a message');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.client.sendAgentMessage(
        toAgentId: agentId,
        body: message,
        // Ask FROM this session. The agent then knows which session to reply in
        // AND which session to request dispatch on — the whole reason this is a
        // message rather than a dispatch.
        originSession: widget.sessionId,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      // Keep the sheet and its input: a failed send must not cost the user what
      // they just typed.
      setState(() {
        _sending = false;
        _error = thrownText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.of(28)),
        child: PageLoader(),
      );
    }
    final workspace = widget.workspaceLabel?.trim() ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (workspace.isNotEmpty) ...[
          Text('Workspace', style: sans(11, color: AppColors.fg3)),
          SizedBox(height: S.s4),
          Text(workspace,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(12, color: AppColors.fg2)),
          SizedBox(height: S.of(14)),
        ],
        Text('Agent', style: sans(11, color: AppColors.fg3)),
        SizedBox(height: S.s4),
        Material(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.sm),
          child: Builder(
            builder: (ctx) => InkWell(
              onTap: _sending ? null : () => _chooseAgent(ctx),
              borderRadius: BorderRadius.circular(R.sm),
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: S.of(10), vertical: S.of(11)),
                child: Row(children: [
                  AppIcon('agent', size: 15, color: AppColors.fg3),
                  SizedBox(width: S.s8),
                  Expanded(
                    child: Text(_agentName ?? 'Choose an agent',
                        style: sans(13,
                            color: _agentName == null
                                ? AppColors.fg3
                                : AppColors.fg1)),
                  ),
                  AppIcon('chevron-down', size: 13, color: AppColors.fg3),
                ]),
              ),
            ),
          ),
        ),
        SizedBox(height: S.of(14)),
        AppField(
          label: 'message',
          controller: _message,
          hint: 'What should this agent do?',
          minLines: 3,
          maxLines: 7,
          enabled: !_sending,
        ),
        if (_error != null) ...[
          SizedBox(height: S.s12),
          ErrorText(_error!, style: sans(12, color: AppColors.fg1)),
        ],
        SizedBox(height: S.of(18)),
        Row(children: [
          if (!kMobile) ...[
            Expanded(
              child: Btn('Cancel',
                  variant: BtnVariant.ghost,
                  full: true,
                  disabled: _sending,
                  onTap: () => Navigator.of(context).pop(false)),
            ),
            SizedBox(width: S.of(10)),
          ],
          Expanded(
            child: Btn('Send', busy: _sending, full: true, onTap: _submit),
          ),
        ]),
      ],
    );
  }
}

/// A direct conversation with one agent.
///
/// This is conversation, not work control: it shows what was said and lets the
/// user reply. A message never authorises a workspace change, so a chat cannot
/// silently start work.
class AgentThreadScreen extends StatefulWidget {
  const AgentThreadScreen({
    super.key,
    required this.client,
    required this.agentId,
    required this.agentName,
    this.subtitle,
    this.onClose,
    this.embedded = false,
    this.tabHeader = false,
    this.showBack = true,
    this.deskTrailing,
    this.onDeskInfo,
    this.onAgentAction,
    this.initialUnread,
    this.focusEventId,
  });

  final DaemonClient client;
  final String agentId;
  final String agentName;

  /// Identity line under the name (`@handle · status`). Supplied by the
  /// caller, which owns the agent record.
  final String? subtitle;

  final VoidCallback? onClose;

  /// Nested under a host that already draws `NavBackRow`.
  final bool embedded;

  /// Desktop shell tab: embedded, but keeps the centred header from v5.
  final bool tabHeader;

  final bool showBack;
  final Widget? deskTrailing;

  /// Desktop shell: the title opens the docked info panel instead of a dialog.
  final VoidCallback? onDeskInfo;

  /// Desktop: opens an agent panel page (model, reach, memory, wakes) from the
  /// Profile popover.
  final ValueChanged<String>? onAgentAction;

  /// Unread count captured before any visible rows are acknowledged. The
  /// divider keeps that entry-time value while the user reads this chat.
  final int? initialUnread;

  /// Scrolls to this message once it is loaded, e.g. from an Open thread.
  final String? focusEventId;

  @override
  State<AgentThreadScreen> createState() => _AgentThreadScreenState();
}

class _AgentThreadScreenState extends State<AgentThreadScreen>
    with ReaderComposerFocus {
  @override
  String get deskKey => 'agent:${widget.agentId}';
  @override
  FocusNode get deskFocus => _inputFocus;

  late final ReaderSearch _search = ReaderSearch(
    rows: () => [
      for (final item in _derivedFor().view.items)
        if (item is! ThreadSystemLine && item.event.eventId.isNotEmpty)
          (item.event.eventId, searchText(item.event.body)),
    ],
    onShow: _scrollToMessage,
  )..addListener(() {
      if (mounted) setState(() {});
    });

  void _closePage() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  String? _fetchedLine;
  CoordinationAgent? _agent;
  final GlobalKey _headerKey = GlobalKey();

  double get _chromeTop => _noChrome || !kMobile ? 0 : StageBar.height;

  late final Swr<List<CoordinationAgent>> _agentFeed;

  void _syncAgent() {
    final all = _agentFeed.data;
    if (all == null || !mounted) return;
    final a = all.where((x) => x.id == widget.agentId).firstOrNull;
    if (a == null) return;
    final line = [
      if (!a.available) 'Paused',
      if (a.profile != null) a.profile!,
    ].join(' \u00b7 ');
    setState(() {
      _fetchedLine = line;
      _agent = a;
    });
  }

  AgentView _view = AgentView.thread;
  String? _filter;
  int _unread = 0;

  void _loadUnread() =>
      agentInboxUnread(widget.client, widget.agentId).then((n) {
        if (mounted) setState(() => _unread = n);
      }).catchError((_) {});

  void _setView(AgentView v) {
    final leftInbox = _view == AgentView.inbox;
    setState(() {
      _view = v;
      _filter = null;
      if (leftInbox) _unread = 0;
    });
    if (v == AgentView.thread) {
      _applyFocus();
      _queueVisibleRead();
    }
    if (leftInbox) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) _loadUnread();
      });
    }
  }

  void _openInfo() => unawaited(showAgentInfo(
        context,
        client: widget.client,
        agentId: widget.agentId,
        name: widget.agentName,
        agent: _agent,
        // Phone: each opens as a page over the agent page, so back returns
        // to it instead of leaving the conversation.
        onOpenInbox: kMobile
            ? () => openAgentRecordsPage(
                context,
                'Inbox',
                widget.agentName,
                () => AgentInboxView(
                    client: widget.client,
                    agentId: widget.agentId,
                    agentName: widget.agentName))
            : () => _setView(AgentView.inbox),
        onOpenBoard: kMobile
            ? () => openAgentRecordsPage(
                context,
                'Board',
                widget.agentName,
                () => AgentBoardView(
                    client: widget.client,
                    agentId: widget.agentId,
                    agentName: widget.agentName))
            : () => _setView(AgentView.board),
        onOpenDesk: () => openAgentDesk(
            context, widget.client, widget.agentId, widget.agentName),
      ));

  Future<void> _openSwitcherMenu(BuildContext anchor) async {
    final picked = await showAppMenu<AgentView>(
      context,
      anchor: anchor,
      below: true,
      alignEnd: true,
      title: 'View',
      items: [
        for (final (v, icon, label) in const [
          (AgentView.thread, 'message', 'Thread'),
          (AgentView.inbox, 'inbox', 'Inbox'),
          (AgentView.board, 'clipboard', 'Board'),
        ])
          appMenuRow<AgentView>(
            value: v,
            icon: icon,
            label: label,
            trailing: v == AgentView.inbox && _unread > 0 ? '$_unread' : null,
            selected: v == _view,
          ),
      ],
    );
    if (picked != null && picked != _view && mounted) _setView(picked);
  }

  Widget _viewBody() {
    final recordsTop = _chromeTop;
    final child = switch (_view) {
      AgentView.thread =>
        KeyedSubtree(key: const ValueKey(AgentView.thread), child: _body()),
      _ => KeyedSubtree(
          key: ValueKey(_view),
          child: Padding(
            padding: EdgeInsets.only(top: recordsTop),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: agentRecordsBody(
                    widget.client, widget.agentId, widget.agentName,
                    board: _view == AgentView.board,
                    filter: _filter,
                    filterChips: !kMobile),
              ),
            ),
          )),
    };
    return AnimatedSwitcher(
      duration: reduceMotion(context) ? Duration.zero : Motion.base,
      switchInCurve: Motion.exit,
      switchOutCurve: Motion.reverse,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, if (current != null) current],
      ),
      child: child,
    );
  }

  void _openActions() => openAgentActions(context,
      client: widget.client,
      agentId: widget.agentId,
      agentName: widget.agentName,
      views: false,
      onDeleted: _closePage);

  List<(String, String?)> get _filters => switch (_view) {
        AgentView.inbox => agentInboxFilters,
        AgentView.board => agentBoardFilters,
        AgentView.thread => const [],
      };

  String get _viewLine {
    final view = switch (_view) {
      AgentView.thread => 'Chat',
      AgentView.inbox => 'Inbox',
      AgentView.board => 'Board',
    };
    final f = _filters.where((f) => f.$2 != null && f.$2 == _filter);
    return f.isEmpty ? view : '$view \u00b7 ${f.first.$1}';
  }

  /// The title menu: the views, the open view's filters, and the rest
  /// of the agent behind More actions.
  Future<void> _openViewMenu({BuildContext? anchor}) async {
    final picked = await showAppMenu<String>(
      context,
      anchor: anchor,
      below: anchor != null,
      items: [
        for (final (v, icon, label) in const [
          (AgentView.thread, 'message', 'Chat'),
          (AgentView.inbox, 'inbox', 'Inbox'),
          (AgentView.board, 'clipboard', 'Board'),
        ])
          appMenuRow<String>(
            value: 'view:${v.name}',
            icon: icon,
            label: label,
            trailing: v == AgentView.inbox && _unread > 0 ? '$_unread' : null,
            selected: v == _view,
          ),
        appMenuRow<String>(
            value: 'desk', icon: 'terminal', label: 'Desk session'),
        if (_filters.isNotEmpty) ...[
          const PopupMenuDivider(),
          appMenuHeading<String>('Show'),
          for (final (label, value) in _filters)
            appMenuRow<String>(
              value: 'filter:${value ?? ''}',
              icon: switch (value) {
                'offer' || 'dispatched' => 'send',
                'message' => 'message',
                'room' => 'users',
                'by-task' => 'clipboard',
                'by-folder' => 'folder',
                'waiting' => 'clock',
                'reported' => 'check-circle',
                'progress' => 'activity',
                'noted' => 'edit',
                _ => 'list',
              },
              label: label,
              selected: value == _filter,
            ),
        ],
        appMenuRow<String>(
          value: 'actions',
          icon: 'more-horizontal',
          label: 'More actions',
          trailingWidget:
              AppIcon('chevron-right', size: 14, color: AppColors.fg3),
        ),
      ],
    );
    if (picked == null || !mounted) return;
    if (picked == 'actions') return _openActions();
    if (picked == 'desk') {
      return openAgentDesk(
          context, widget.client, widget.agentId, widget.agentName);
    }
    if (picked.startsWith('view:')) {
      final v = AgentView.values.byName(picked.substring(5));
      if (v != _view) _setView(v);
      return;
    }
    if (picked.startsWith('filter:')) {
      final f = picked.substring(7);
      setState(() => _filter = f.isEmpty ? null : f);
    }
  }

  final _input = MessageItemInput();
  final _inputFocus = FocusNode();
  final _scroll = AnchoredScrollController();
  final ChatBottomTracker _bottom = ChatBottomTracker();
  final Set<String> _shownIds = {};
  bool _rowsSeeded = false;
  // Desktop turn space: kept inactive so sending animates smoothly instead of jumping.

  final Map<String, GlobalKey> _messageKeys = {};
  CoordinationEvent? _replyTo;

  /// Why the message now back in the box did not go out.
  String _notSent = '';

  /// Messages that did not go. Each keeps its bubble, dimmed, with Retry and
  /// Edit under it, so nothing typed disappears.
  final Map<String, _FailedSend> _failed = {};
  final Set<String> _retrying = {};

  /// Set when the answer is to these words of [_replyTo] rather than all of it.
  String _replyWords = '';
  List<CoordinationEvent> _events = const [];
  List<CoordinationEvent> _older = const [];
  Future<bool>? _olderFetch;
  bool get _loadingOlder => _olderFetch != null;
  // Unsent here or by a live frame; hidden until a reload brings the redacted copy.
  final Set<String> _unsentIds = {};
  // Oldest sequence fetched, hidden rows included, so paging never re-asks
  // for a range whose only rows were unsent.
  int? _oldestFetched;
  StreamSubscription<dynamic>? _unsentSub;
  Map<String, MessageDelivery> _deliveries = const {};
  bool _loading = true;
  bool _sending = false;
  // Local bubbles that rise in from the composer once; the echo replaces them.
  final Set<String> _sendInIds = {};
  // Server event id -> the local id its bubble was first drawn under.
  final Map<String, String> _flightAlias = {};
  final _sendKeys = RequestKeys();
  final GlobalKey _inputFieldKey = GlobalKey();
  String? _error;
  late final Swr<DirectThreadPage> _thread;
  late final Swr<List<SessionInfo>> _sessionsFeed;

  String? get _openThreadId {
    for (final e in _events) {
      if (e.threadId.isNotEmpty) return e.threadId;
    }
    return null;
  }

  late final ComposerAttachmentController _attachments =
      ComposerAttachmentController(
    client: widget.client,
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
  );

  @visibleForTesting
  void debugSeedAttachment(String name) => _attachments.debugSeed(name);

  late final VoiceNoteController _voice = VoiceNoteController(
    client: widget.client,
    filePrefix: 'snippet-agent-voice',
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
    onConfirmTake: _attachVoiceBytes,
  );

  int? _initialUnread;
  int? _unreadDividerSequence;

  late final ThreadComposerKit _kit = ThreadComposerKit(
    input: _input,
    attachments: _attachments,
    voice: _voice,
    draftKey: Drafts.keyFor(widget.client.baseUrl, 'agent:${widget.agentId}'),
    onToast: (msg) {
      if (mounted) toast(context, msg);
    },
  );

  @override
  void initState() {
    super.initState();
    visibleNotificationThread.value = directThreadIdFor(widget.agentId);
    DraftSink.register(this, (t) {
      _input.text = t;
      _input.selection = TextSelection.collapsed(offset: t.length);
      _inputFocus.requestFocus();
    });
    _kit.start();
    _agentFeed = watchCoordinationAgents(widget.client, onChange: _syncAgent);
    _syncAgent();
    _loadUnread();
    _initialUnread = widget.initialUnread;
    _loadProviders();
    _sessionsFeed = Swr<List<SessionInfo>>(
      client: widget.client,
      key: 'agent-thread-sessions:${widget.agentId}',
      fetch: () async {
        final all = await widget.client.sessions();
        return [
          for (final s in all)
            if (deskSessionAgents(s).contains(widget.agentId)) s
        ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));
      },
      revalidateOn: (e) =>
          Swr.sessionStatus(e) || e['kind'] == 'session_decision',
      onChange: _syncSessions,
    );
    _takeSessions(_sessionsFeed.data ?? const []);
    _thread = Swr<DirectThreadPage>(
      client: widget.client,
      key: 'agent-thread:${widget.agentId}',
      fetch: _fetchLatest,
      revalidateOn: (e) =>
          Swr.coordinationForThread(e, _openThreadId) ||
          e['kind'] == 'session_decision',
      onChange: _sync,
    );
    _noteFetched(_thread.data?.events ?? const []);
    _events = withoutUnsent(_withOlder(_thread.data?.events ?? const []));
    _deliveries = _thread.data?.deliveries ?? const {};
    _loading = _thread.data == null;
    _scroll.addListener(_maybeLoadOlder);
    _focusPending = widget.focusEventId;
    _applyFocus();
    _queueVisibleRead();
    _unsentSub = widget.client.deviceEvents.stream.listen((frame) {
      final unsent = MessageUnsentFrame.parse(frame);
      if (unsent == null ||
          !unsent
              .concerns(_openThreadId ?? directThreadIdFor(widget.agentId))) {
        return;
      }
      _dropUnsent(unsent.eventId);
    });
  }

  @override
  void didUpdateWidget(covariant AgentThreadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusEventId != oldWidget.focusEventId) {
      _focusTicket++;
      _focusReadReady = false;
      _focusPending = widget.focusEventId;
      _applyFocus();
    }
  }

  void _noteFetched(Iterable<CoordinationEvent> fetched) {
    for (final e in fetched) {
      if (isUnsentEvent(e)) _unsentIds.add(e.eventId);
      if (e.sequence > 0 &&
          (_oldestFetched == null || e.sequence < _oldestFetched!)) {
        _oldestFetched = e.sequence;
      }
    }
  }

  void _dropUnsent(String eventId) {
    if (!mounted) return;
    setState(() {
      _unsentIds.add(eventId);
      _events = withoutUnsent(_events, _unsentIds);
      _older = withoutUnsent(_older, _unsentIds);
      _unechoed.removeWhere((e) => e.eventId == eventId);
      if (_replyTo?.eventId == eventId) _replyTo = null;
    });
  }

  void _unsend(CoordinationEvent e) => unawaited(confirmAndUnsend(context,
      client: widget.client, event: e, onGone: _dropUnsent));

  static const _page = 100;

  /// Keep the count captured on entry and derive the divider once, locally.
  void _markUnreadBoundary() {
    if (_unreadDividerSequence != null || _events.isEmpty) return;
    final unread = _initialUnread;
    if (unread == null || unread <= 0) {
      _unreadDividerSequence = -1;
      return;
    }
    var left = unread;
    var at = _events.length - 1;
    for (; at >= 0; at--) {
      final e = _events[at];
      if (e.actorKind == 'human' || isReactionEvent(e) || _isProtocolOnly(e)) {
        continue;
      }
      left--;
      if (left <= 0) break;
    }
    if (at < 0) at = 0;
    _unreadDividerSequence = _events[at].sequence;
  }

  /// The newest page. Daemons before newest-first paging answer `latest` with
  /// the oldest page, so walk forward to the tail when that happens.
  Future<DirectThreadPage> _fetchLatest() async {
    final c = widget.client;
    final first = await c.agentThreadPage(
        peerId: widget.agentId, latest: true, limit: _page);
    var events = first.events;
    if (events.length < _page || events.first.sequence > 1) return first;
    final deliveries = {...first.deliveries};
    for (var i = 0; i < 50; i++) {
      final next = await c.agentThreadPage(
          peerId: widget.agentId,
          afterSequence: events.last.sequence,
          limit: _page);
      if (next.events.isEmpty) break;
      events = [...events, ...next.events];
      deliveries.addAll(next.deliveries);
      if (next.events.length < _page) break;
    }
    return DirectThreadPage(
        events: events,
        deliveries: deliveries,
        readThroughSupported: first.readThroughSupported);
  }

  // Like sessions: nearing the top of the reversed list pages in older messages.
  void _maybeLoadOlder() {
    if (!_scroll.hasClients || _loadingOlder || !_hasOlder || _focusing) return;
    final p = _scroll.position;
    if (p.maxScrollExtent - p.pixels < 600) _loadOlder();
  }

  @override
  void dispose() {
    if (!kMobile) _search.dispose();
    if (visibleNotificationThread.value == directThreadIdFor(widget.agentId)) {
      visibleNotificationThread.value = null;
    }
    DraftSink.unregister(this);
    _unsentSub?.cancel();
    _thread.dispose();
    _sessionsFeed.dispose();
    _agentFeed.dispose();
    _kit.dispose();
    _attachments.dispose();
    _voice.dispose();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) => _thread.refresh();

  List<CoordinationEvent> _withOlder(List<CoordinationEvent> newest) {
    if (_older.isEmpty) return newest;
    final from = newest.isEmpty ? null : newest.first.sequence;
    return [
      for (final e in _older)
        if (from == null || e.sequence < from) e,
      ...newest,
    ];
  }

  int? get _oldestLoaded {
    int? oldest = _oldestFetched;
    for (final e in _events) {
      if (e.sequence > 0) {
        if (oldest == null || e.sequence < oldest) oldest = e.sequence;
        break;
      }
    }
    return oldest;
  }

  bool get _hasOlder => (_oldestLoaded ?? 0) > 1;

  Future<bool> _loadOlder() {
    final running = _olderFetch;
    if (running != null) return running;
    if (!_hasOlder) return Future.value(true);
    final oldest = _oldestLoaded!;
    final pending = _fetchOlder(oldest).whenComplete(() {
      if (mounted) setState(() => _olderFetch = null);
    });
    setState(() {
      _olderFetch = pending;
    });
    return pending;
  }

  Future<bool> _fetchOlder(int oldest) async {
    try {
      final page = await widget.client.agentThreadPage(
          peerId: widget.agentId, beforeSequence: oldest, limit: 150);
      if (!mounted) return false;
      // An older daemon ignores before_sequence; keep only what is older.
      final fetched = [
        for (final e in page.events)
          if (e.sequence > 0 && e.sequence < oldest) e
      ];
      _noteFetched(fetched);
      // Nothing older came back: stop asking for this range.
      if (fetched.isEmpty) _oldestFetched = 1;
      final older = withoutUnsent(fetched, _unsentIds);
      for (final e in older) {
        _shownIds.add(_rowIdFor(e));
      }
      setState(() {
        _older = [...older, ..._older];
        _deliveries = {...page.deliveries, ..._deliveries};
        _events = [...older, ..._events];
      });
      return true;
    } catch (e) {
      if (mounted && !_focusing) toast(context, thrownText(e), danger: true);
      return false;
    }
  }

  // Sent but not yet in a fetched list; merged back so a refetch can't hide them.
  final List<CoordinationEvent> _unechoed = [];

  static int _newestSequence(List<CoordinationEvent> events) {
    var newest = 0;
    for (final e in events) {
      if (e.sequence > newest) newest = e.sequence;
    }
    return newest;
  }

  static bool _isProtocolOnly(CoordinationEvent e) {
    final raw = e.payload['body'];
    return raw is String && raw.trim().isNotEmpty && e.body.trim().isEmpty;
  }

  void _sync() {
    if (!mounted) return;
    final next = _thread.data;
    if (next != null) {
      final keys = {
        for (final e in next.events) ...[
          if (e.idempotencyKey.isNotEmpty) e.idempotencyKey,
          if (_flightAlias[e.eventId] case final localId?) localId,
        ],
      };
      _unechoed.removeWhere((p) => keys.contains(p.idempotencyKey));
    }
    if (next != null) _noteFetched(next.events);
    final merged = next == null
        ? null
        : withoutUnsent([..._withOlder(next.events), ..._unechoed], _unsentIds);
    final hadNew = merged != null &&
        (_newestSequence(merged) > _newestSequence(_events) ||
            (_newestSequence(merged) == 0 && merged.length > _events.length));
    final first = _events.isEmpty;
    final arrived = merged == null || first ? 0 : newFrom(_events, merged);
    setState(() {
      if (merged != null) _events = merged;
      _markUnreadBoundary();
      if (next != null) _deliveries = {..._deliveries, ...next.deliveries};
      _loading = _thread.loading;
      _error = next == null && _thread.error != null
          ? thrownText(_thread.error!)
          : null;
    });
    if (hadNew) {
      if (!first && _bottom.stickToBottom) _jumpToBottom();
      if (!_bottom.stickToBottom) {
        setState(() {
          _unreadBelow = true;
          _newBelow += arrived;
        });
      }
    }
    _applyFocus();
    // Don't react to incoming data while the reader is up in history. Scrolling
    // itself can still acknowledge whichever older messages reach the viewport.
    if (_bottom.stickToBottom) _queueVisibleRead();
  }

  String? _focusPending;
  int _focusTicket = 0;
  int? _focusingTicket;
  bool get _focusing => _focusingTicket == _focusTicket;

  void _applyFocus() {
    final id = _focusPending;
    if (id == null || id.isEmpty || _loading || _view != AgentView.thread) {
      return;
    }
    _focusPending = null;
    unawaited(_focusMessage(id));
  }

  /// Explicit focus (a link or the in-chat question indicator) can page older
  /// history. Ordinary transcript loads never fetch it just to look for a link.
  Future<void> _focusMessage(String id, {bool openQuestionOnly = false}) async {
    final ticket = ++_focusTicket;
    bool current() => mounted && ticket == _focusTicket;
    bool hasTarget() => _events.any((e) => e.eventId == id);
    _focusingTicket = ticket;
    try {
      // Wait for the newest page to render before paging or scrolling.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !current()) return;
      if (!hasTarget() && _thread.validating) {
        await _thread.revalidate();
        if (!mounted || !current()) return;
      }
      if (_error != null) {
        toast(context, "Couldn't load that part of the chat");
        return;
      }
      while (
          current() && !hasTarget() && !_unsentIds.contains(id) && _hasOlder) {
        if (!await _loadOlder()) {
          if (mounted && current()) {
            toast(context, "Couldn't load that part of the chat");
          }
          return;
        }
      }
      if (!mounted || !current()) return;
      if (openQuestionOnly && !_chatQuestions.any((q) => q.eventId == id)) {
        return;
      }
      if (!hasTarget() || _derivedFor().view.indexOf(id) < 0) {
        toast(context, "Can't find the original message in this chat");
        return;
      }
      setState(() => _jumped = (id, ticket));
      final revealed = await _revealFocusedMessage(id, current);
      if (!mounted || !current()) return;
      if (revealed) {
        _focusReadReady = true;
      } else if (_view == AgentView.thread) {
        toast(context, "Couldn't jump to that message");
      }
    } finally {
      if (_focusingTicket == ticket) {
        _focusingTicket = null;
        if (current() && _focusReadReady) {
          _queueVisibleRead();
          WidgetsBinding.instance.ensureVisualUpdate();
        }
      }
    }
  }

  /// The message a link, reply or search last went to.
  (String, int)? _jumped;

  Object? _jumpTo(String id) => id.isEmpty
      ? null
      : _jumped?.$1 == id
          ? _jumped
          : _search.open && _search.current == id
              ? 'search'
              : null;

  Future<bool> _revealFocusedMessage(String id, bool Function() current) =>
      revealRow(
        _scroll,
        count: () => _derivedFor().view.items.length,
        target: () => _derivedFor().view.indexOf(id),
        rowContext: (i) =>
            _messageKeys[_derivedFor().view.items[i].event.eventId]
                ?.currentContext,
        current: () => current() && _view == AgentView.thread,
      );

  String _rowIdFor(CoordinationEvent e) =>
      _flightAlias[e.eventId] ??
      (e.idempotencyKey.isNotEmpty && _sendInIds.contains(e.idempotencyKey)
          ? e.idempotencyKey
          : (e.eventId.isNotEmpty ? e.eventId : 'seq-${e.sequence}'));

  bool _onScroll(ScrollNotification n) {
    // The floating jump button shows only while scrolled up.
    if (_bottom.handleScroll(n, _scroll) && mounted) {
      if (_bottom.stickToBottom) {
        _unreadBelow = false;
        _newBelow = 0;
      }
      setState(() {});
    }
    if (n.depth == 0 && !_bottom.userScrolling && !_focusing) {
      _focusReadReady = true;
      _queueVisibleRead();
    }
    return false;
  }

  /// Unread messages wait below the reader: the jump button carries a dot.
  late bool _unreadBelow = _startsUnread;
  bool get _startsUnread => (_initialUnread ?? 0) > 0;
  late int _newBelow = _initialUnread ?? 0;

  void _rowResized(double delta, double? bottomInViewport) =>
      _bottom.rowResized(_scroll, delta, bottomInViewport);

  int _readThrough = 0;
  bool _readQueued = false;
  bool _readInFlight = false;
  bool _focusReadReady = false;

  void _queueVisibleRead() {
    if (_readQueued ||
        _readInFlight ||
        _focusing ||
        _thread.data?.readThroughSupported != true ||
        ((widget.focusEventId?.isNotEmpty ?? false) && !_focusReadReady)) {
      return;
    }
    _readQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readQueued = false;
      if (!mounted ||
          _view != AgentView.thread ||
          _focusing ||
          _thread.data?.readThroughSupported != true ||
          !_scroll.hasClients ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
        return;
      }
      final candidate = _lastVisibleUnread();
      if (candidate != null) unawaited(_acknowledgeVisible(candidate));
    });
  }

  CoordinationEvent? _lastVisibleUnread() {
    CoordinationEvent? latest;
    for (final event in _events.reversed) {
      if (event.sequence <= _readThrough ||
          event.eventId.isEmpty ||
          (latest != null && event.sequence <= latest.sequence)) {
        continue;
      }
      final box =
          _messageKeys[event.eventId]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (RenderAbstractViewport.maybeOf(box) case final RenderBox viewport
          when viewport.attached && viewport.hasSize && !_offstage(viewport)) {
        final bounds = MatrixUtils.transformRect(
            box.getTransformTo(viewport), Offset.zero & box.size);
        if (bounds.overlaps(Offset.zero & viewport.size)) latest = event;
      }
    }
    return latest;
  }

  bool _offstage(RenderObject render) {
    for (RenderObject? node = render; node != null; node = node.parent) {
      if (node is RenderOffstage && node.offstage) return true;
    }
    return false;
  }

  Future<void> _acknowledgeVisible(CoordinationEvent event) async {
    _readInFlight = true;
    final client = widget.client;
    final agentId = widget.agentId;
    var accepted = false;
    try {
      await client.markAgentThreadReadThrough(
          peerId: agentId, sequence: event.sequence, eventId: event.eventId);
      accepted = true;
      _readThrough = event.sequence;
      // A later event may already have arrived. Refresh the server count rather
      // than zeroing the whole chat after a partial acknowledgment.
      unawaited(syncDirectMessages(
              Instance(name: '', url: client.baseUrl, token: client.token),
              client: client)
          .catchError((Object _) {}));
    } catch (_) {
      // The next layout or scroll may retry. Never fall back to "mark all".
    } finally {
      _readInFlight = false;
      if (accepted && mounted) {
        _queueVisibleRead();
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  // The transcript is reversed, so the newest message is offset 0.
  void _jumpToLatest() {
    _bottom.stickToBottom = true;
    _unreadBelow = false;
    _newBelow = 0;
    setState(() {});
    _jumpToBottom();
  }

  void _jumpToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bottom.scrollToBottom(_scroll, context, animated: animated);
    });
  }

  Future<void> _attachVoiceBytes(Uint8List bytes, String name) =>
      _attachments.attachRecordedTake(bytes, name, _voice.uploadTake);

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _notSent = '';
    });
    try {
      await _sendUnlocked();
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      } else {
        _sending = false;
      }
    }
  }

  Future<void> _sendUnlocked() async {
    if (!_attachments.checkSendable()) return;
    if (_voice.isRecording) {
      await _voice.stop();
    }
    if (_voice.hasTake) {
      final ok = await _voice.confirmTake(_attachVoiceBytes);
      if (!ok) return;
    }
    if (!_attachments.checkSendable()) return;
    if (!_attachments.checkSendLimit()) return;
    var body = _attachments.bodyWith(_input.text);
    if (!_attachments.checkMessage(body)) return;
    final files = _attachments.outgoing(body);
    if (body.isEmpty && files.isEmpty) return;
    final replyWords = _replyTo == null ? '' : _replyWords;
    if (replyWords.isNotEmpty) body = '${quoteWords(replyWords)}\n\n$body';
    final sentDrafts = _attachments.readyDrafts();
    final typed = _input.text;
    final replyTarget = _replyTo;
    final replyToId = replyTarget?.eventId;
    const scope = 'composer';
    final signature = jsonEncode([
      body,
      replyToId,
      for (final item in files) item.toSend(),
    ]);
    if (Drafts.instance.attempt(_kit.draftKey, signature) case final before?) {
      _sendKeys.resume(scope, signature, before);
    }
    final key = 'local-${_sendKeys.take(scope, signature)}';
    final pending = CoordinationEvent.fromJson({
      'event_id': key,
      'event_type': 'direct_message.sent',
      'actor_kind': 'human',
      'actor_id': 'local',
      'payload': {
        'body': body,
        if (files.isNotEmpty) 'meta': [for (final a in files) a.toSend()],
        if (files.any((a) => a.isVisibleFile))
          'attachments': [
            for (final a in files)
              if (a.isVisibleFile) a.toJson()
          ],
        if (replyToId != null && replyToId.isNotEmpty) 'reply_to': replyToId,
      },
      'idempotency_key': key,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    SendFlight.arm(_inputFieldKey);
    _input.clear();
    _attachments.clear();
    unawaited(_voice.discard());
    _unechoed.add(pending);
    _sendInIds.add(key);
    _rowsSeeded = true;
    _bottom.stickToBottom = true;
    setState(() {
      _replyTo = null;
      _events = [..._events, pending];
    });
    _jumpToBottom(animated: true);
    final failed = _FailedSend(
      body: body,
      files: files,
      replyToId: replyToId,
      draft: Draft(text: typed, attachments: sentDrafts),
      replyTarget: replyTarget,
      replyWords: replyWords,
    );
    await _post(key, failed);
  }

  /// Sends one message under its key. A failure keeps the bubble in place and
  /// marks it not sent instead of taking it back off the screen.
  Future<bool> _post(String key, _FailedSend m) async {
    const scope = 'composer';
    try {
      final sent = await widget.client.sendAgentMessage(
        toAgentId: widget.agentId,
        body: m.body,
        idempotencyKey: key,
        replyTo: m.replyToId,
        attachments: m.files,
      );
      _sendKeys.settle(scope);
      Drafts.instance.settleAttempt(_kit.draftKey);
      if (sent.eventId.isNotEmpty) _flightAlias[sent.eventId] = key;
      if (!mounted) return true;
      await _load(silent: true);
      return true;
    } catch (e) {
      if (!mounted) {
        if (!kMobile) {
          _keepAttempt(key);
          Drafts.instance.putBack(_kit.draftKey, m.draft);
        }
        return false;
      }
      // A matching live echo is already proof of delivery if the POST response
      // happened to time out. A repeated body is not proof.
      if (_events.any((p) => p.eventId != key && p.idempotencyKey == key)) {
        _sendKeys.settle(scope);
        return true;
      }
      if (!isTransientFailure(e)) _sendKeys.settle(scope);
      setState(() => _failed[key] = m);
      return false;
    }
  }

  /// The draft may be sent again after a restart, under the same key.
  void _keepAttempt(String key) {
    if (_sendKeys.held('composer') case (final signature, final used)
        when key == 'local-$used') {
      Drafts.instance.keepAttempt(_kit.draftKey, signature, used);
    }
  }

  Future<void> _retryFailed(String key) async {
    final m = _failed[key];
    if (m == null || _retrying.contains(key)) return;
    setState(() => _retrying.add(key));
    final ok = await _post(key, m);
    if (!mounted) return;
    setState(() {
      _retrying.remove(key);
      if (ok) _failed.remove(key);
    });
  }

  /// Takes the message back into the composer to change it.
  void _editFailed(String key) {
    final m = _failed.remove(key);
    if (m == null) return;
    _unechoed.removeWhere((p) => p.eventId == key);
    setState(() {
      if (_replyTo == null && m.replyTarget != null) {
        _replyTo = m.replyTarget;
        _replyWords = m.replyWords;
      }
      _events = [
        for (final ev in _events)
          if (ev.eventId != key) ev
      ];
    });
    if (kMobile) {
      if (_input.text.isEmpty) _input.text = m.draft.text;
      if (_attachments.isEmpty) _attachments.restore(m.draft.attachments);
    } else {
      _keepAttempt(key);
      _kit.putBack(m.draft);
    }
    _inputFocus.requestFocus();
  }

  /// A message that did not go sits a step back from the ones that did.
  Widget _dimIf(bool dim, Widget child) =>
      dim ? Opacity(opacity: 0.65, child: child) : child;

  Widget _notSentLine(CoordinationEvent e) => NotSentLine(
        busy: _retrying.contains(e.eventId),
        onRetry: () => unawaited(_retryFailed(e.eventId)),
        onEdit: () => _editFailed(e.eventId),
      );

  Future<void> _sendReaction(CoordinationEvent target, String reaction) async {
    if (target.eventId.isEmpty) return;
    final shown = messageReactionEmoji(reaction);
    final remove = (groupMessageReactions(_events)[target.eventId] ?? const [])
        .any((r) => r.mine && r.name == shown);
    final key = 'local-react-${DateTime.now().microsecondsSinceEpoch}';
    final pending = CoordinationEvent.fromJson({
      'event_id': key,
      'event_type': 'direct_message.sent',
      'actor_kind': 'human',
      'actor_id': 'local',
      'payload': {
        'body': '',
        'kind': 'reaction',
        'reply_to': target.eventId,
        'reaction': reaction,
        if (remove) 'removed': true,
      },
      'idempotency_key': key,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _unechoed.add(pending);
    setState(() => _events = [..._events, pending]);
    try {
      final sent = await widget.client.sendAgentMessage(
        toAgentId: widget.agentId,
        body: '',
        idempotencyKey: key,
        replyTo: target.eventId,
        reaction: reaction,
        remove: remove,
      );
      if (sent.eventId.isNotEmpty) _flightAlias[sent.eventId] = key;
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      _unechoed.removeWhere((p) => p.eventId == key);
      if (!mounted) return;
      setState(() => _events = [
            for (final ev in _events)
              if (ev.eventId != key) ev
          ]);
      toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _sendChoice(CoordinationEvent target, String choice) async {
    if (target.eventId.isEmpty) return;
    final key = 'local-choice-${DateTime.now().microsecondsSinceEpoch}';
    final pending = CoordinationEvent.fromJson({
      'event_id': key,
      'event_type': 'direct_message.sent',
      'actor_kind': 'human',
      'actor_id': 'local',
      'payload': {
        'body': choice,
        'reply_to': target.eventId,
      },
      'idempotency_key': key,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _unechoed.add(pending);
    setState(() => _events = [..._events, pending]);
    _jumpToBottom();
    try {
      final sent = await widget.client.sendAgentMessage(
        toAgentId: widget.agentId,
        body: choice,
        idempotencyKey: key,
        replyTo: target.eventId,
      );
      if (sent.eventId.isNotEmpty) _flightAlias[sent.eventId] = key;
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      _unechoed.removeWhere((p) => p.eventId == key);
      if (!mounted) return;
      setState(() => _events = [
            for (final ev in _events)
              if (ev.eventId != key) ev
          ]);
      toast(context, thrownText(e), danger: true);
    }
  }

  void _startReply(CoordinationEvent target,
      {WidgetBuilder? bubble, String words = ''}) {
    _replyWords = words;
    if (!kMobile) {
      final anchor = DeskReplyAnchor.take();
      if (anchor != null) {
        final quote = words.isNotEmpty ? words : _quoteText(target);
        void inBox(String text) {
          setState(() {
            _replyTo = target;
            _replyWords = words;
          });
          if (_input.text.trim().isEmpty) _input.text = text;
        }

        openDeskReplyBox(
          context,
          anchor: anchor,
          quote: quote,
          onSend: (text) {
            if (!mounted) return;
            final draft = _input.text;
            setState(() {
              _replyTo = target;
              _replyWords = words;
            });
            _input.text = text;
            unawaited(_send().whenComplete(() {
              if (mounted && draft.trim().isNotEmpty && _input.text.isEmpty) {
                _input.text = draft;
              }
            }));
          },
          onClose: (text) {
            if (!mounted || text.trim().isEmpty) return;
            inBox(text);
          },
          onVoice: !kCanRecord
              ? null
              : (text) {
                  if (!mounted) return;
                  inBox(text);
                  unawaited(_voice.toggleRecording());
                },
        );
        return;
      }
    }
    if (!kMobile || bubble == null) {
      setState(() => _replyTo = target);
      _inputFocus.requestFocus();
      return;
    }
    // Phone: the focused reply. What was already typed moves into it and
    // comes back to the composer if the reply is closed unsent.
    final draft = _input.text;
    _input.clear();
    final at = _eventTime(target);
    unawaited(showPhoneReplyFocus(
      context,
      header: ReplyFocusHeader(name: widget.agentName, agentId: widget.agentId),
      time: at == null ? null : '${_dayLabel(at)} ${_clockLabel(at)}',
      mine: target.actorKind == 'human',
      bubbleBuilder: bubble,
      initialText: draft,
      onSend: (text) {
        if (!mounted) return;
        setState(() => _replyTo = target);
        _input.text = text;
        unawaited(_send());
      },
      onClose: (text) {
        if (!mounted || text.trim().isEmpty) return;
        setState(() => _replyTo = target);
        _input.text = text;
      },
    ));
  }

  GlobalKey _keyForEvent(String eventId) =>
      _messageKeys.putIfAbsent(eventId, GlobalKey.new);

  void _scrollToMessage(String eventId) {
    final view = _derivedFor().view;
    final ctx = _messageKeys[eventId]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.3,
        duration: reduceMotion(context) ? Duration.zero : Motion.fast,
        curve: Motion.enter,
      );
      return;
    }
    if (!_scroll.hasClients || view.items.isEmpty) return;
    final idx = view.indexOf(eventId);
    if (idx < 0) return;
    if (!kMobile) {
      unawaited(_revealFocusedMessage(eventId, () => mounted));
      return;
    }
    final fraction = (idx / view.items.length).clamp(0.0, 1.0);
    _scroll.jumpTo(_scroll.position.maxScrollExtent * (1 - fraction));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = _messageKeys[eventId]?.currentContext;
      if (after != null) {
        Scrollable.ensureVisible(after, alignment: 0.3);
      }
    });
  }

  // The scene sits outside the SafeArea so the header frost can reach
  // up behind the status bar, as on the session screen.
  Widget _chrome(Widget body, bool hideChrome) => kMobile
      ? MkThreadBackdrop(
          enabled: !hideChrome,
          statusTop: StatusInset.page(context),
          child: StatusInset(
              top: hideChrome ? 0 : StatusInset.page(context), child: body),
        )
      : body;

  @override
  Widget build(BuildContext context) {
    // Wrapped in Material because presentScreen's non-rounded frames are plain
    // Containers — no Material ancestor — while a TextField and the icon buttons
    // here require one.
    final hideChrome = _noChrome;
    // A chat with one agent: its transcript shows no faces.
    return ChatFaces(
        show: false,
        child: ValueListenableBuilder<Map<String, String>>(
          valueListenable: agentCharacters,
          builder: (_, __, child) => ChatAgentScope(
            agentColor: agentTintFor(widget.agentId) ?? AppColors.accent,
            child: child!,
          ),
          child: _kit.dropTarget(Material(
            color: kMobile ? AppColors.pageCanvas : AppColors.surface1,
            child: !kMobile
                ? ReaderBox.wrap(Column(children: [
                    _deskHeader(),
                    Expanded(
                      child: Stack(children: [
                        Positioned.fill(child: _viewBody()),
                        if (_view == AgentView.thread) _jump(16, 12),
                      ]),
                    ),
                    if (_view == AgentView.thread) _composer(),
                  ]))
                : _chrome(
                    SafeArea(
                      top: !hideChrome,
                      bottom: false,
                      child: Column(
                        children: [
                          Expanded(
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(child: _viewBody()),
                                if (!hideChrome)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    top: 0,
                                    child: _header(),
                                  ),
                                if (_view == AgentView.thread) _jump(12, 8),
                              ],
                            ),
                          ),
                          if (_view == AgentView.thread) _composer(),
                        ],
                      ),
                    ),
                    hideChrome),
          )),
        ));
  }

  Widget _jump(double right, double bottom) => Positioned(
        left: kMobile ? null : 0,
        right: kMobile ? right : 0,
        bottom: bottom,
        child: Center(
          widthFactor: kMobile ? 1 : null,
          heightFactor: 1,
          child: JumpToLatest(
            visible: !_bottom.stickToBottom,
            unread: _unreadBelow,
            count: _newBelow,
            onTap: _jumpToLatest,
          ),
        ),
      );

  /// The chip's second line: the profile (or Paused), then what the agent
  /// is doing right now.
  static String _cap(String w) =>
      w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}';

  // The role an agent's full name carries after " | ", if any.
  String _role() {
    final n = _agent?.fullName ?? widget.agentName;
    final i = n.indexOf(' | ');
    return i < 0 ? '' : n.substring(i + 3).trim();
  }

  String _stageSubtitle(String subtitle) {
    final p = widget.client.presence.presenceForAgentId(widget.agentId);
    final prof = _agent?.deskProfile ?? _agent?.profile;
    // v8 phone frame: provider, then state.
    final meta = profileMeta(_profiles, prof);
    final prov =
        (meta.provider ?? '').isEmpty ? '' : prettyProvider(meta.provider!);
    final named = prov.isNotEmpty ? prov : meta.label;
    final status = p == null ? '' : _cap(PresenceStore.chatWord(p));
    final cut = subtitle.indexOf(' \u00b7 ');
    final head =
        named.isNotEmpty ? named : (cut < 0 ? '' : subtitle.substring(0, cut));
    if (status.isEmpty) return head.isEmpty ? subtitle : head;
    return head.isEmpty ? status : '$head \u00b7 $status';
  }

  bool get _noChrome => widget.embedded && !widget.tabHeader;

  Widget _header() {
    final subtitle = (widget.subtitle ?? _fetchedLine ?? '').trim();
    final canPop = !widget.embedded &&
        widget.showBack &&
        (widget.onClose != null || Navigator.of(context).canPop());
    final onTap = _view == AgentView.thread
        ? (widget.onDeskInfo ?? _openInfo)
        : () => _openViewMenu();
    return ListenableBuilder(
      listenable: widget.client.presence,
      builder: (_, __) {
        return KeyedSubtree(
          key: _headerKey,
          child: StageBar(
            members: [
              StageMember(widget.agentId, state: AgentCharacterState.idle),
            ],
            // Variant C: a 1:1 chat shows no avatar, header included.
            hideAvatar: true,
            title: widget.agentName,
            subtitleProvider: _agent?.deskProfile ?? _agent?.profile,
            subtitle: _view == AgentView.thread
                ? _stageSubtitle(subtitle)
                : _viewLine,
            onTap: onTap,
            onBack: canPop ? _closePage : null,
            trailing: widget.tabHeader ? widget.deskTrailing : null,
          ),
        );
      },
    );
  }

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  static const _months = [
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
    'Dec',
  ];

  static DateTime? _eventTime(CoordinationEvent e) =>
      DateTime.tryParse(e.createdAt)?.toLocal();

  static String _clockLabel(DateTime t) => wallClock(t);

  /// The day marker.
  static Widget _stampLine(DateTime at) => ChatDayLine(at);

  static String _dayLabel(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(t.year, t.month, t.day))
        .inDays;
    if (days == 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days > 1 && days < 7) return _weekdays[t.weekday - 1];
    final date = '${t.day} ${_months[t.month - 1]}';
    return t.year == now.year ? date : '$date ${t.year}';
  }

  bool _hasTaskOrigin(CoordinationEvent e) {
    if (e.actorKind == 'human') return false;
    final origin = e.payload['origin_session'];
    // Lead's session is its own inbox.
    return origin is String &&
        origin.isNotEmpty &&
        origin != 'inbox-${widget.agentId}' &&
        origin != widget.agentId;
  }

  Widget _body() {
    final topPad = !kMobile
        ? kTranscriptTop
        : _noChrome
            ? 12.0
            : StageBar.height;
    if (_loading) {
      return Padding(
        padding: EdgeInsets.only(top: _chromeTop),
        child: const ChatSkeleton(),
      );
    }
    if (_error != null) {
      return Padding(
        padding: EdgeInsets.only(top: _chromeTop),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(S.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon('alert-circle', size: 24, color: AppColors.fg2),
                SizedBox(height: S.of(10)),
                ErrorText(kMobile ? _error! : "Couldn't load messages",
                    textAlign: TextAlign.center,
                    style: sans(13, color: AppColors.fg2)),
                SizedBox(height: S.of(14)),
                Btn('Retry', small: true, onTap: () => _load(silent: false)),
              ],
            ),
          ),
        ),
      );
    }
    final d = _derivedFor();
    final items = d.view.items;
    if (items.isEmpty) {
      final caps = _agent?.capabilities ?? const <String>[];
      return LayoutBuilder(
        builder: (_, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: c.maxHeight,
            child: ChatEmptyIntro(
              ids: [widget.agentId],
              name: widget.agentName,
              purpose: _role(),
              skills: [for (final x in caps) _cap(x.replaceAll('-', ' '))],
              note: 'No messages yet',
              onRefresh: () => unawaited(_load(silent: true)),
              stale: _thread.error != null,
              suggestions: kMobile
                  ? const [
                      'What are you working on right now?',
                      'Summarise what changed today',
                      'What needs my attention?',
                    ]
                  : const [],
              onSuggest: (t) {
                _input.text = t;
                _input.selection = TextSelection.collapsed(offset: t.length);
              },
            ),
          ),
        ),
      );
    }
    final byId = d.view.byId;
    final cards = d.cards;
    final reactionsByTarget = d.view.reactions;
    final n = items.length;
    if (!_rowsSeeded) {
      _rowsSeeded = true;
      for (final item in items) {
        _shownIds.add(_rowIdFor(item.event));
      }
    }
    final rowIndex = <Key, int>{
      for (var at = 0; at < n; at++)
        ValueKey(_rowIdFor(items[at].event)): n - at,
    };
    final quiet = chatQuietMarks(items);
    // Seen shows once, under your newest message, when the agent read it.
    _seenEventId = null;
    for (var at = n - 1; at >= 0; at--) {
      final e = items[at].event;
      if (e.actorKind == 'human') {
        _seenEventId = e.eventId;
        break;
      }
    }
    return PullToRefresh(
      onRefresh: () => _load(silent: true),
      reverse: true,
      indicatorTop: topPad + 6,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: _messageList(
          padding: kMobile
              ? EdgeInsets.fromLTRB(S.s16, topPad, S.s16, S.s16)
              // With the composer's own 8, the last line ends 22 above it.
              : EdgeInsets.fromLTRB(kTranscriptSide, topPad,
                  kTranscriptSide, kTranscriptEnd),
          itemCount: n + 1 + (_hasOlder ? 1 : 0),
          findChildIndexCallback: (key) => rowIndex[key],
          itemBuilder: (_, i) {
            if (i == 0) {
              return const SizedBox.shrink();
            }
            if (i == n + 1) {
              return _wideCap(_earlierAction());
            }
            debugAgentMessageRowBuilds++;
            final at = n - i;
            final item = items[at];
            final ev = item.event;
            if (quiet.hidden.contains(at)) {
              return KeyedSubtree(
                  key: ValueKey(_rowIdFor(ev)),
                  child: const SizedBox.shrink());
            }
            if (cards[ev]?.key == const ValueKey('settled')) {
              return const SizedBox.shrink();
            }
            final rowId = _rowIdFor(ev);
            final fresh = _rowsSeeded && _shownIds.add(rowId);
            // A task update names its task itself, so it needs no origin
            // note and stays in the agent's run.
            final origin =
                _hasTaskOrigin(ev) && !(item is ThreadCard && item.namesTask);
            // The face and name come back when someone else speaks or the
            // day changes, not after a quiet while.
            final first = item.first || item.dayBreak || origin;
            final last = item.last ||
                (at + 1 < n &&
                    (items[at + 1].dayBreak ||
                        (_hasTaskOrigin(items[at + 1].event) &&
                            !(items[at + 1] is ThreadCard &&
                                (items[at + 1] as ThreadCard).namesTask))));
            final topGap = at == 0
                ? 0.0
                : !kMobile
                    ? (first ? kBubbleTurnGap : kBubbleRunGap)
                    : (first ? ChatColors.groupGap : ChatColors.runGap);
            // A picture or preview in the middle keeps clear room around it.
            final gap = gapAroundCentred(topGap,
                row: cards[ev], above: at > 0 ? cards[items[at - 1].event] : null);
            final message = _messageRow(
              item,
              card: cards[ev],
              byId: byId,
              reactions: reactionsByTarget[ev.eventId] ?? const [],
              tail: last,
              showStamp: item.dayBreak,
              showOrigin: origin,
              head: first,
              prevId: at > 0 ? items[at - 1].event.eventId : null,
              marks: quiet.marks[at],
            );
            final row =
                _wideCap(CardJump(jump: _jumpTo(ev.eventId), child: message));
            final unreadHere = kMobile &&
                _unreadDividerSequence != null &&
                _unreadDividerSequence! > 0 &&
                ev.sequence == _unreadDividerSequence;
            return KeyedSubtree(
              key: ValueKey(rowId),
              child: RowSizeWatch(
                onResize: _rowResized,
                child: MessageEnter(
                  animate: fresh &&
                      _bottom.stickToBottom &&
                      !(kMobile && _sendInIds.contains(rowId)),
                  child: Padding(
                    padding: EdgeInsets.only(top: at == 0 ? 0 : gap),
                    child: unreadHere
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child:
                                    UnreadDivider(count: _initialUnread ?? 1),
                              ),
                              row,
                            ],
                          )
                        : row,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // Always keep one Scrollable attached to _scroll (no ListView/CustomScrollView swaps).
  Widget _messageList({
    required EdgeInsets padding,
    required int itemCount,
    required int? Function(Key) findChildIndexCallback,
    required IndexedWidgetBuilder itemBuilder,
  }) =>
      OpenCards(
        chat: widget.agentId,
        onMoving: (now) => _bottom.cardMoving(now, _scroll),
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          scrollCacheExtent: ScrollCacheExtent.pixels(400),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          itemCount: itemCount,
          findChildIndexCallback: findChildIndexCallback,
          itemBuilder: itemBuilder,
        ),
      );

  ({
    List<CoordinationEvent> source,
    ThreadView view,
    Map<CoordinationEvent, Widget> cards
  })? _derived;

  ({
    List<CoordinationEvent> source,
    ThreadView view,
    Map<CoordinationEvent, Widget> cards
  }) _derivedFor() {
    final cached = _derived;
    if (cached != null && identical(cached.source, _events)) return cached;
    final view = classifyThread(
      _events,
      ThreadCtx(
        surface: ThreadSurface.dm,
        desktop: !kMobile,
        agentName: (id) => id == widget.agentId ? widget.agentName : id,
      ),
    );
    final cards = <CoordinationEvent, Widget>{};
    for (final item in view.items) {
      if (item is! ThreadCard) continue;
      final card = agentThreadEventCard(
        item.event,
        client: widget.client,
        agentId: widget.agentId,
        events: _events,
      );
      // An approval that went through leaves no row on desktop.
      if (card is DecidedCard && card.settledAway) {
        cards[item.event] = const SizedBox.shrink(key: ValueKey('settled'));
        continue;
      }
      if (card != null) cards[item.event] = card;
    }
    // Desktop: artifacts sent one after another show as one stack on the
    // first one's row, with a real preview where they have one; the rest
    // leave no row. A lone one is the same framed card without arrows.
    for (final stack in view.stacks.values) {
      final parts = [
        for (final e in stack)
          if (artifactStackPart(e, widget.agentId) case final p?) p
      ];
      if (parts.isEmpty) continue;
      final items = [for (final p in parts) p.item];
      final artifacts = {
        for (final p in parts)
          if (p.artifact != null) p.item.path: p.artifact!
      };
      void openFile(StackItem f) =>
          openMedia(context, widget.client, f.path, gallery: [
            for (final p in parts)
              if (p.artifact == null) p.item.path
          ]);
      // The phone: one row of rounded tiles to swipe, or one that fills the
      // message width.
      cards[stack.first] = kMobile
          ? PhoneArtifactRow(
              key: ValueKey('stack-${stack.first.eventId}'),
              client: widget.client,
              items: items,
              artifacts: artifacts,
              onOpenFile: openFile)
          : ArtifactStack(
              key: ValueKey('stack-${stack.first.eventId}'),
              client: widget.client,
              items: items,
              artifacts: artifacts,
              onOpenFile: openFile,
            );
      for (final e in stack.skip(1)) {
        cards[e] = const SizedBox.shrink(key: ValueKey('settled'));
      }
    }
    return _derived = (source: _events, view: view, cards: cards);
  }

  Widget _messageContent(
    ThreadItem item, {
    required bool mine,
    Widget Function(Widget child)? wrapText,
    Widget? quote,
  }) {
    final e = item.event;
    final msg = item is ThreadMessage ? item : null;
    return ChatMessageWithAttachments(
      meta: e.payload['meta'],
      eventId: e.eventId,
      client: widget.client,
      body: msg?.text ??
          stripHarnessEnvelopes(
              e.payload['body'] is String ? e.payload['body'] as String : ''),
      draft: !mine && e.payload['is_draft'] == true,
      forwarded: msg?.forwarded,
      attachments: e.payload['attachments'],
      mine: mine,
      wrapText: wrapText,
      quote: quote,
    );
  }

  /// Reactions ride the bubble's bottom corner as one small pill.
  Widget _withTapback(Widget bubble, Widget Function(Widget)? tuck,
          {required bool mine}) =>
      tuck == null ? bubble : tuck(bubble);

  /// Seen: once the peer has read your newest message, its small face sits
  /// under that one message only; nothing while delivered or sending.
  String? _seenEventId;

  Widget _seenLine(CoordinationEvent e, {bool lift = true}) {
    if (e.eventId != _seenEventId || _deliveries[e.eventId]?.readAt == null) {
      return const SizedBox.shrink();
    }
    // Desktop: a plain "Seen" under the bubble's corner.
    if (!kMobile) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, right: 4),
        child: Align(
          alignment: Alignment.centerRight,
          child: Semantics(
            label: 'Seen by ${widget.agentName}',
            excludeSemantics: true,
            child: SeenFaces(
              key: const ValueKey('seen-faces'),
              agentIds: [widget.agentId],
              names: [widget.agentName],
              size: 14,
            ),
          ),
        ),
      );
    }
    // The agent's small face tucked under the bubble's corner.
    return Transform.translate(
      offset: Offset(-6, lift ? -7 : 2),
      child: Align(
        alignment: Alignment.centerRight,
        child: SeenFaces(
          key: const ValueKey('seen-faces'),
          agentIds: [widget.agentId],
          names: [widget.agentName],
        ),
      ),
    );
  }

  Widget _systemRow(ThreadSystemLine item, {required bool showStamp}) {
    final e = item.event;
    final at = _eventTime(e);
    final kind = groupNoticeKind(e);
    return KeyedSubtree(
      key: e.eventId.isEmpty ? null : _keyForEvent(e.eventId),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showStamp && at != null) _stampLine(at),
          GroupNotice(
            text: item.text,
            handoffBrief: groupHandoffBrief(e),
            kind: kind,
            time: kind == GroupNoticeKind.plain || at == null
                ? null
                : _clockLabel(at),
            fromAgent: kind == GroupNoticeKind.turn
                ? (e.payload['from_agent_id']?.toString() ?? e.actorId)
                : null,
            toAgent: kind == GroupNoticeKind.turn
                ? e.payload['to_agent_id']?.toString()
                : null,
          ),
        ],
      ),
    );
  }

  /// What the quoted message was about, or how it starts.
  static String _quoteText(CoordinationEvent e) {
    final title = e.payload['title'];
    final text = title is String && title.trim().isNotEmpty
        ? visibleMessageWords(title.trim())
        : quotePreviewText(e.body, field: e.payload['attachments']);
    return text.characters.length > 80
        ? '${text.characters.take(80)}\u2026'
        : text;
  }

  ReaderQuote _deskQuote(String id, CoordinationEvent? target) => ReaderQuote(
        text: _unsentIds.contains(id)
            ? 'Original message deleted'
            : target == null
                ? 'Original message unavailable'
                : _quoteText(target),
        author: target == null || _unsentIds.contains(id)
            ? null
            : target.actorKind == 'human'
                ? 'You'
                : widget.agentName,
        onTap: target == null ? null : () => _scrollToMessage(id),
      );

  Widget _deskRow(
    ThreadItem item, {
    required Widget? card,
    required bool mine,
    required DateTime? at,
    required bool showStamp,
    required bool showOrigin,
    required List<ReactionGroup> reactions,
    required Widget? quote,
    bool head = true,
    List<ToolStep>? marks,
  }) {
    final e = item.event;
    final choices = eventChoices(e);
    final task = e.payload['about_task'];
    final content = card == null
        ? _dimIf(mine && _failed.containsKey(e.eventId),
            _messageContent(item, mine: mine))
        : card is DeskApprovalCard ||
                card is DecidedCard ||
                card is AgentQuestionsCard ||
                card is ArtifactStack ||
                (item is ThreadCard && item.taskUpdate)
            ? card
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440), child: card);
    final flightId = _flightAlias[e.eventId] ??
        (_sendInIds.contains(e.idempotencyKey) ? e.idempotencyKey : e.eventId);
    if (flightId != e.eventId && e.eventId.isNotEmpty) {
      _messageKeys[e.eventId] = _keyForEvent(flightId);
    }
    return Column(
      key: flightId.isEmpty ? null : _keyForEvent(flightId),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showStamp && at != null) _stampLine(at),
        MessageBubbleInteractive(
          text: e.body,
          mine: mine,
          at: at,
          onReply: () => _startReply(e),
          onQuote: (words) => _startReply(e, words: words),
          onReact: (name) => unawaited(_sendReaction(e, name)),
          onUnsend: canUnsend(e) ? () => _unsend(e) : null,
          onTrack: mine && e.eventId.isNotEmpty
              ? () => unawaited(trackMessage(context,
                  client: widget.client,
                  event: e,
                  nameOf: (id) => widget.agentName))
              : null,
          onInfo: !mine && e.payload['meta'] is! List
              ? null
              : () => showDirectMessageInfo(
                    context,
                    client: widget.client,
                    event: e,
                    recipientName: widget.agentName,
                    delivery: _deliveries[e.eventId],
                    acceptedAt: at,
                  ),
          builder: (_, __, bubbleKey) => ReaderBubble(
              key: bubbleKey,
              mine: mine,
              boxed: card == null,
              wide: card is ArtifactStack || card is DeskApprovalCard,
              name: mine ? 'You' : widget.agentName,
              faceId: mine ? null : widget.agentId,
              firstOfRun: head,
              time: at == null ? null : wallClock(at),
              decorate: (bubble) => ReactionTuck(
                    reactions: reactions,
                    mine: mine,
                    onReact: (name) => unawaited(_sendReaction(e, name)),
                    child: bubble,
                  ),
              sending: mine &&
                  !_failed.containsKey(e.eventId) &&
                  _unechoed.any((p) => p.eventId == e.eventId),
              note: !showOrigin
                  ? null
                  : task is String && task.isNotEmpty
                      ? 'from a task'
                      : 'from a work session',
              quote: quote,
              // Quiet lines after the message: its marks at the right.
              trailing: marks == null
                  ? null
                  : RunTag(
                      key: ValueKey('marks-${e.eventId}'),
                      steps: marks,
                      open: false,
                      run: 'marks-${e.eventId}',
                      onTap: () {}),
              found: _search.open && _search.current == e.eventId,
              footer: choices.isEmpty
                  ? null
                  : ChatChoices(
                      choices: choices,
                      chosen: chosenReplyFor(e, _events),
                      onPick: (c) => unawaited(_sendChoice(e, c)),
                    ),
              child: content),
        ),
        if (mine && _failed.containsKey(e.eventId))
          Align(alignment: Alignment.centerRight, child: _notSentLine(e)),
      ],
    );
  }

  Widget _messageRow(
    ThreadItem item, {
    Widget? card,
    Map<String, CoordinationEvent> byId = const {},
    List<ReactionGroup> reactions = const [],
    required bool tail,
    required bool showStamp,
    required bool showOrigin,
    bool head = false,
    String? prevId,
    List<ToolStep>? marks,
  }) {
    if (item is ThreadSystemLine) {
      return _systemRow(item, showStamp: showStamp);
    }
    final e = item.event;
    // The local human is the only `human` actor, so everything else is the peer.
    final mine = e.actorKind == 'human';
    final at = _eventTime(e);
    // A restart notice is the harness, not the agent: a system line.
    final systemLine = !mine &&
            e.body.trim().startsWith('Snippet restarted while') &&
            e.body.trim().endsWith('it will pick this up.')
        ? 'Snippet restarted mid-reply; it will pick this up'
        : null;
    if (systemLine != null) {
      return KeyedSubtree(
        key: e.eventId.isEmpty ? null : _keyForEvent(e.eventId),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showStamp && at != null) _stampLine(at),
            ChatSystemLine(systemLine),
          ],
        ),
      );
    }
    final replyToId = e.replyTo;
    final quotedTarget = replyToId == null ? null : byId[replyToId];
    if (!kMobile) {
      return _deskRow(item,
          card: card,
          mine: mine,
          at: at,
          showStamp: showStamp,
          showOrigin: showOrigin,
          reactions: reactions,
          head: head,
          marks: marks,
          quote: replyToId == null ||
                  replyToId == prevId ||
                  e.body.startsWith('> ')
              // A reply right under the message it answers, or one that
              // quotes its own words, needs no quote.
              ? null
              : _deskQuote(replyToId, quotedTarget));
    }
    final quotedLine = replyToId == null
        ? null
        : ReplyContextLine(
            text: quotedTarget != null
                ? quotePreviewText(quotedTarget.body,
                    field: quotedTarget.payload['attachments'])
                : 'Original message unavailable',
            mine: mine,
            deleted: _unsentIds.contains(replyToId),
            onTap: quotedTarget != null
                ? () => _scrollToMessage(quotedTarget.eventId)
                : null,
          );
    // Reactions: one pill tucked onto the bubble's bottom corner.
    final Widget Function(Widget)? chips = reactions.isEmpty
        ? null
        : (bubble) => ReactionTuck(
              reactions: reactions,
              mine: mine,
              onReact: (name) => unawaited(_sendReaction(e, name)),
              child: bubble,
            );
    final aboutTask = e.payload['about_task'];
    final receiptDelivery = _deliveries[e.eventId];
    final notSent = mine && _failed.containsKey(e.eventId);
    final receiptSending =
        mine && !notSent && _unechoed.any((p) => p.eventId == e.eventId);
    // The server's copy of a message sent here takes over the local bubble's
    // row (same idempotency key), so the send animation is not restarted.
    final flightId = _flightAlias[e.eventId] ??
        (_sendInIds.contains(e.idempotencyKey) ? e.idempotencyKey : e.eventId);
    if (flightId != e.eventId && e.eventId.isNotEmpty) {
      _messageKeys[e.eventId] = _keyForEvent(flightId);
    }
    final rowKey = flightId.isEmpty ? null : _keyForEvent(flightId);
    final choices = eventChoices(e);
    final chosen = choices.isEmpty ? null : chosenReplyFor(e, _events);

    // A forward's quote needs the run width, not the reply's.
    final forwards = item is ThreadMessage && item.forwarded != null;
    final hugBody = !mine && !forwards
        ? chatHugText(item is ThreadMessage
            ? item.text
            : stripHarnessEnvelopes(
                e.payload['body'] is String ? e.payload['body'] as String : ''))
        : null;
    // The reply box shows the bare bubble; the lifted copy draws exactly
    // what sits in the message's lift slot, its quote and reactions too.
    Widget focusBubble(BuildContext _) {
      if (card != null) return card;
      return _messageContent(
        item,
        mine: mine,
        wrapText: (child) => ChatBubble(
            mine: mine,
            tail: tail,
            first: head,
            hug: child is ChatPieceText ? chatHugText(child.text) : hugBody,
            child: child),
      );
    }

    final Widget content = MessageBubbleInteractive(
      text: e.body,
      mine: mine,
      onReply: () => _startReply(e, bubble: focusBubble),
      onReact: (name) => unawaited(_sendReaction(e, name)),
      onUnsend: canUnsend(e) ? () => _unsend(e) : null,
      onTrack: mine && e.eventId.isNotEmpty
          ? () => unawaited(trackMessage(context,
              client: widget.client,
              event: e,
              nameOf: (id) => widget.agentName))
          : null,
      onInfo: !mine && e.payload['meta'] is! List
          ? null
          : () => showDirectMessageInfo(
                context,
                client: widget.client,
                event: e,
                recipientName: widget.agentName,
                delivery: receiptDelivery,
                acceptedAt: at,
              ),
      focusBuilder: (ctx) => card != null
          ? card
          : _withTapback(
              _messageContent(
                item,
                mine: mine,
                quote: quotedLine,
                wrapText: (child) => ChatBubble(
                    mine: mine,
                    tail: tail,
                    first: head,
                    hug: mine
                        ? null
                        : child is ChatPieceText
                            ? chatHugText(child.text)
                            : hugBody,
                    child: child),
              ),
              chips,
              mine: mine),
      builder: (_, __, bubbleKey) {
        if (card != null) {
          final keyedCard = MessageLiftSlot(key: bubbleKey, child: card);
          final cappedCard = card is DeskApprovalCard ||
                  card is DecidedCard ||
                  card is AgentQuestionsCard
              ? keyedCard
              : ChatBubbleRow(mine: false, fill: true, child: keyedCard);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (quotedLine != null)
                Padding(
                  padding: EdgeInsets.only(left: S.s4, bottom: S.s2),
                  child: quotedLine,
                ),
              _withTapback(cappedCard, chips, mine: false),
            ],
          );
        }
        final reading = false;
        if (!mine) {
          // Variant C: a 1:1 has no avatar or name; the agent's turn is a
          // left bubble and the title bar names the peer.
          return ChatBubbleRow(
            mine: false,
            trailingText: bubbleWidthText(e.body,
                attachments: e.payload['attachments'],
                meta: e.payload['meta']),
            trailing: marks == null
                ? null
                : PhoneRunTag(
                    key: ValueKey('marks-${e.eventId}'),
                    steps: marks,
                    client: widget.client),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MessageLiftSlot(
                  key: bubbleKey,
                  child: _withTapback(
                    _messageContent(
                      item,
                      mine: false,
                      quote: quotedLine,
                      wrapText: (child) => ChatBubble(
                          mine: false,
                          tail: tail,
                          first: head,
                          hug: child is ChatPieceText
                              ? chatHugText(child.text)
                              : hugBody,
                          child: child),
                    ),
                    chips,
                    mine: false,
                  ),
                ),
              ],
            ),
          );
        }
        return ChatBubbleRow(
          mine: mine,
          fill: reading,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _dimIf(
                  notSent,
                  MessageLiftSlot(
                    key: bubbleKey,
                    child: _withTapback(
                      _messageContent(
                        item,
                        mine: mine,
                        quote: quotedLine,
                        wrapText: (child) => ChatBubble(
                            mine: mine, tail: tail, first: head, child: child),
                      ),
                      chips,
                      mine: mine,
                    ),
                  )),
              // Variant C drops read ticks; only an in-flight send shows.
              if (receiptSending)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: ReceiptTicks(delivered: false, sending: true),
                ),
              if (notSent) _notSentLine(e),
              // Variant C: "Seen" under your newest message, once read.
              if (mine) _seenLine(e, lift: chips == null),
            ],
          ),
        );
      },
    );

    return KeyedSubtree(
      key: rowKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showStamp && at != null) _stampLine(at),
          if (showOrigin)
            ChatSystemLine(
              aboutTask is String && aboutTask.isNotEmpty
                  ? 'from a task'
                  : 'from a work session',
              align: Alignment.centerLeft,
            ),
          _sendInIds.contains(flightId)
              // Faint while pending; solid once the server has it.
              ? Opacity(
                  opacity:
                      _unechoed.any((p) => p.eventId == e.eventId) ? 0.55 : 1,
                  child: SendFlightTarget(child: content))
              : content,
          if (choices.isNotEmpty)
            LayoutBuilder(
              builder: (_, box) {
                final max = box.maxWidth.isFinite ? box.maxWidth : 520.0;
                return Align(
                  alignment:
                      mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: max),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: S.s6,
                        left: mine || card != null ? 0 : S.of(5),
                        right: mine ? (card != null ? 0 : S.of(5)) : 0,
                      ),
                      child: ChatChoices(
                        choices: choices,
                        chosen: chosen,
                        onPick: (choice) => unawaited(_sendChoice(e, choice)),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Map<String, InferenceProfile> _profiles = const {};
  List<SessionInfo> _agentSessions = const [];

  void _syncSessions() {
    final next = _sessionsFeed.data;
    if (!mounted || next == null) return;
    setState(() => _takeSessions(next));
  }

  /// Rows the list shows for this agent, some of them led by another.
  int _listed = 0;

  void _takeSessions(List<SessionInfo> all) {
    _listed = all.where(deskListed).length;
    _agentSessions = [
      for (final s in all)
        if (s.displayAgentId == widget.agentId) s
    ];
  }

  Future<void> _loadProviders() async {
    try {
      final cfg = await widget.client.getConfig();
      if (mounted) {
        setState(() => _profiles = {
              for (final p in cfg.profiles) p.name: p,
            });
      }
    } catch (_) {}
  }

  Widget _earlierAction() => Padding(
        key: const ValueKey('load-earlier'),
        padding: EdgeInsets.only(bottom: S.s12),
        child: Center(
          child: _loadingOlder
              ? const SizedBox(
                  height: 28, child: Center(child: Spinner(size: 14)))
              : TextAction('Show earlier messages',
                  icon: 'history', onTap: _loadOlder),
        ),
      );

  /// Desktop: the agent, what it is doing and on what, in the reader's band.
  Widget _deskHeader() {
    if (_search.open && _view == AgentView.thread) {
      return ReaderHeader(
          child: ReaderSearchBar(search: _search, partial: _hasOlder));
    }
    return ListenableBuilder(
        listenable: widget.client.presence,
        builder: (_, __) => _deskHeaderBar());
  }

  Widget _deskHeaderBar() {
    final a = _agent;
    final pending = a?.externalAttention;
    bool askingForInput(SessionInfo s) =>
        pending?.any((item) => item.sessionId == s.id) ?? sessionNeedsYou(s);
    final asking = [
      for (final s in _agentSessions)
        if (askingForInput(s)) s
    ];
    final live = [
      for (final s in _agentSessions)
        if (!s.settled && !askingForInput(s) && sessionBusy(s)) s
    ];
    final p = widget.client.presence.presenceForAgentId(widget.agentId);
    final waiting = p?.state == 'waiting' ? p!.detail : null;
    final onYou = waiting == '' || waiting == 'user';
    final Widget? needs = (a?.needsYouCount ?? 0) > 0 || asking.isNotEmpty
        ? ReaderNeedsYou(
            since: sinceOf(asking.isNotEmpty
                ? asking.first.lastActive
                : onYou
                    ? p!.since
                    : 0))
        : onYou
            ? ReaderNeedsYou(label: 'Waiting on you', since: sinceOf(p!.since))
            : null;
    final sessions = _listed > 0
        ? ', $_listed ${_listed == 1 ? 'session' : 'sessions'}'
        : '';
    final state = needs != null
        ? ''
        : waiting != null
            ? 'Waiting on $waiting'
            : live.isNotEmpty
                ? 'Working$sessions'
                : a != null && !a.available
                    ? 'Paused'
                    : 'Available$sessions';
    final profileKey = (a?.deskProfile ?? a?.profile ?? '').trim();
    final prof = _profiles[profileKey];
    final modelLabel = prof != null && prof.model.trim().isNotEmpty
        ? prettyModel(prof.model)
        : (profileKey.isNotEmpty ? prettyProfile(profileKey) : '');
    final rawFolder = _agentSessions
            .map((s) => s.projectFolder.trim())
            .where((f) => f.isNotEmpty)
            .firstOrNull ??
        '';
    final wsName =
        rawFolder.isEmpty ? '' : lastPathSegment(rawFolder, ifEmpty: rawFolder);
    final docked =
        widget.embedded || ShellRequestScope.maybeOf(context) != null;
    return ReaderHeader(
      title: widget.agentName,
      detail: _view == AgentView.thread
          ? [
              if (state.isNotEmpty) state,
              if (modelLabel.isNotEmpty) modelLabel,
              if (wsName.isNotEmpty) 'in $wsName',
            ].join(' \u00b7 ')
          : _viewLine,
      status: needs,
      actions: [
        if (_view == AgentView.thread)
          ReaderIconButton('search',
              key: const ValueKey('reader-search'),
              tooltip: 'Search this chat',
              onTap: _search.show),
        if (widget.onAgentAction != null && a != null)
          Builder(
            builder: (c) => ReaderIconButton('agent',
                tooltip: 'Profile',
                onTap: () => showAgentProfilePopover(c,
                    client: widget.client,
                    agent: a,
                    workspace: wsName.isEmpty ? null : wsName,
                    onAction: widget.onAgentAction!)),
          )
        else if (!widget.embedded)
          ReaderIconButton('info',
              tooltip: 'View agent', onTap: widget.onDeskInfo ?? _openInfo),
        // A docked agent's Work view is in the window's own tabs.
        if (!widget.embedded)
          Builder(
            builder: (c) => ReaderIconButton('layers',
                tooltip: _unread > 0
                    ? 'Switch view, $_unread unread'
                    : 'Switch view',
                onTap: () => _openSwitcherMenu(c)),
          ),
        if (docked)
          const ReaderPanelButton()
        else if (widget.onClose != null)
          ReaderIconButton('x', tooltip: 'Close', onTap: widget.onClose),
      ],
    );
  }

  Widget _wideCap(Widget child) => kMobile ? child : ChatMeasure(child: child);

  List<AgentAttentionItem> get _chatQuestions =>
      _agent
          ?.questionsIn(_openThreadId ?? directThreadIdFor(widget.agentId))
          .toList() ??
      const [];

  Future<void> _showChatQuestion(BuildContext anchor) async {
    final questions = _chatQuestions;
    if (questions.isEmpty) return;
    CoordinationEvent? eventOf(AgentAttentionItem ask) =>
        _events.where((e) => e.eventId == ask.eventId).firstOrNull;
    // Each row leads with the question itself; when it was asked is the
    // quiet line under it.
    String words(AgentAttentionItem ask) {
      final e = eventOf(ask);
      final q = e?.payload['question'];
      final asked = q is Map ? '${q['question'] ?? q['title'] ?? ''}'.trim() : '';
      final text = asked.isNotEmpty
          ? asked
          : hideAttachmentMarkers(e?.body ?? '').trim();
      final one = text.replaceAll(RegExp(r'\s+'), ' ');
      return one.isEmpty ? ask.label : one;
    }

    String? when(AgentAttentionItem ask) {
      final at = eventOf(ask) == null ? null : _eventTime(eventOf(ask)!);
      return at == null ? null : wallClock(at);
    }

    final AgentAttentionItem? item;
    if (questions.length == 1) {
      item = questions.single;
    } else if (!kMobile) {
      item = await showAppMenu<AgentAttentionItem>(
        context,
        anchor: anchor,
        alignCentre: true,
        items: [
          appMenuHeading<AgentAttentionItem>('Open questions'),
          for (final ask in questions)
            appMenuRow<AgentAttentionItem>(
              value: ask,
              icon: null,
              labelLines: 2,
              label: words(ask),
              description: when(ask),
            ),
        ],
      );
    } else {
      item = await showAppSheet<AgentAttentionItem>(
        context,
        title: 'Open questions',
        child: Builder(
          builder: (sheet) => MkGroup(
            flush: true,
            children: [
              for (final ask in questions)
                MkGroupRow(
                  label: words(ask),
                  subtitle: when(ask),
                  onTap: () => Navigator.of(sheet).pop(ask),
                ),
            ],
          ),
        ),
      );
    }
    if (!mounted || item == null) return;
    await _focusMessage(item.eventId!, openQuestionOnly: true);
  }

  Widget _composer() {
    final liveAsk = liveDeskAskSession(_agentSessions, widget.agentId);
    final showLiveAsk =
        liveAsk != null && !coordinationAskPendingForSession(_events, liveAsk);
    final reply = _replyTo == null
        ? null
        : PendingReplyBanner(
            author:
                _replyTo!.actorKind == 'human' ? 'yourself' : widget.agentName,
            text: _replyWords.isNotEmpty
                ? _replyWords
                : quotePreviewText(_replyTo!.body,
                    field: _replyTo!.payload['attachments']),
            onClear: () => setState(() => _replyTo = null),
          );
    bool canSend() =>
        (_input.text.trim().isNotEmpty ||
            _attachments.isNotEmpty ||
            _voice.isActive) &&
        !_sending &&
        !_attachments.isUploading;
    final presence = widget.client.presence;
    return ListenableBuilder(
      listenable: Listenable.merge([presence, _kit.dragging]),
      builder: (context, _) => ChatComposer(
        input: _input,
        focus: _inputFocus,
        fieldKey: _inputFieldKey,
        hint: 'Message ${widget.agentName}',
        highlight: _kit.dragging.value,
        quietCapsule: true,
        shortcuts: _kit.shortcuts(
            canSend: canSend,
            onSend: () => unawaited(_send()),
            extra: {
              if (!kMobile && _replyTo != null)
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    setState(() => _replyTo = null),
            }),
        contentInsertion: _kit.keyboardContent,
        // The desk answers this thread; its work sessions have their own stop.
        running: (presence.forSession('inbox-${widget.agentId}')?.state ??
                'waiting') !=
            'waiting',
        onStop: _stopAgent,
        stopping: _stopping,
        fileProblem: () => _attachments.problem,
        notSent: _notSent,
        lastSent: () => _events.reversed
            .where((e) => e.actorKind == 'human' && !isReactionEvent(e))
            .map((e) => hideAttachmentMarkers(e.body).trim())
            .firstWhere((text) => text.isNotEmpty, orElse: () => ''),
        voice: _voice,
        listen: _attachments,
        attentionExclude: liveAsk?.id ?? 'inbox-${widget.agentId}',
        above: [
          LiveLinkStrip(
              live: widget.client.deviceEvents.live,
              onRetry: widget.client.deviceEvents.retryNow),
          if (_chatQuestions.isNotEmpty)
            Align(
              alignment: Alignment.center,
              child: Builder(
                builder: (anchor) => TextAction(
                  _chatQuestions.length == 1
                      ? '1 open question'
                      : '${_chatQuestions.length} open questions',
                  key: const ValueKey('chat-open-questions'),
                  icon: 'chevron-up',
                  onTap: _loadingOlder ? null : () => _showChatQuestion(anchor),
                ),
              ),
            ),
          if (showLiveAsk)
            Padding(
              padding: EdgeInsets.only(bottom: S.s8),
              child: LiveDeskAskCard(
                session: liveAsk,
                client: widget.client,
                agentId: widget.agentId,
                agentName: widget.agentName,
                onOpenDesk: () => openAgentDesk(
                  context,
                  widget.client,
                  widget.agentId,
                  widget.agentName,
                  sessionId: liveAsk.id,
                  title: liveAsk.title.trim().isEmpty
                      ? '${widget.agentName} desk'
                      : liveAsk.title,
                ),
              ),
            ),
        ],
        banner: reply,
        attachments: () => _attachments.isNotEmpty
            ? _attachments.buildBar(context,
                input: _input, onInsertText: _kit.putBackText)
            : null,
        onAttach: () => unawaited(_attachments.pickFromSheet(context)),
        onAttachPhotos: () =>
            unawaited(_attachments.pickFiles(imagesOnly: true)),
        onAttachFrom: (a) =>
            unawaited(_attachments.pickFromSheet(context, anchor: a)),
        sending: _sending,
        fileCount: _attachments.fileCount,
        uploading: _attachments.isUploading,
        hasDraft: () =>
            _input.text.trim().isNotEmpty || _attachments.isNotEmpty,
        canSend: canSend,
        onSend: () => unawaited(_send()),
      ),
    );
  }

  bool _stopping = false;

  Future<void> _stopAgent() async {
    if (!kMobile) {
      if (_stopping) return;
      setState(() => _stopping = true);
    }
    final ok = await quickSend(
        client: widget.client,
        session: 'inbox-${widget.agentId}',
        action: const QuickInterrupt());
    // The state the desk reports follows a moment later.
    if (ok && !kMobile) await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    if (_stopping) setState(() => _stopping = false);
    if (!ok) toast(context, "Couldn't stop ${widget.agentName}");
  }
}

/// Open the message sheet for a session, reporting whether anything was sent so
/// the caller can refresh a roster or board.
Future<bool> showAgentWorkSheet(
  BuildContext context, {
  required DaemonClient client,
  required String sessionId,
  String? initialAgentId,
  String? workspaceLabel,
}) async {
  final done = await showAppSheet<bool>(
    context,
    title: 'Message an agent',
    maxWidth: 520,
    maxHeight: 620,
    child: AgentWorkSheet(
      client: client,
      sessionId: sessionId,
      initialAgentId: initialAgentId,
      workspaceLabel: workspaceLabel,
    ),
  );
  return done == true;
}

/// Open a direct conversation with one agent.
void openAgentThread(
  BuildContext context, {
  required DaemonClient client,
  required String agentId,
  required String agentName,
  int? initialUnread,
  String? focusEventId,
}) {
  if (kMobile) {
    Widget page(BuildContext _) => AgentThreadScreen(
          client: client,
          agentId: agentId,
          agentName: agentName,
          initialUnread: initialUnread,
          focusEventId: focusEventId,
          onClose: () => Navigator.pop(context),
        );
    Navigator.of(context)
        .push<void>(AppPageRoute<void>(grow: true, builder: page));
    return;
  }
  presentScreen(
    context,
    style: PanelStyle.drawer,
    purpose: ShellPanelPurpose.conversation,
    panelId: agentId,
    originClient: client,
    maxWidth: 720,
    maxHeight: 720,
    builder: (_, close) => AgentThreadScreen(
      client: client,
      agentId: agentId,
      agentName: agentName,
      focusEventId: focusEventId,
      onClose: close,
      showBack: false,
    ),
  );
}

@visibleForTesting
int debugAgentMessageRowBuilds = 0;

/// What a message that did not go needs to be sent again or edited.
class _FailedSend {
  _FailedSend({
    required this.body,
    required this.files,
    required this.replyToId,
    required this.draft,
    required this.replyTarget,
    required this.replyWords,
  });
  final String body;
  final List<MessageAttachment> files;
  final String? replyToId;
  final Draft draft;
  final CoordinationEvent? replyTarget;
  final String replyWords;
}

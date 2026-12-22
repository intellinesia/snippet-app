import 'package:flutter/material.dart';

import '../ambient_loop.dart';
import '../chat/agent_cluster.dart';
import '../api.dart';
import '../clock.dart';
import '../crew_status.dart';
import '../markdown_preview.dart';
import '../message_reactions.dart' show messageReactionEmoji;
import '../models.dart';
import '../pins.dart';
import '../platform.dart';
import '../presence.dart';
import '../composer/composer_pill.dart' show C7;
import '../theme.dart';
import '../widgets.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kMiddleMouseButton;
import 'package:flutter/services.dart';
import '../mochi.dart';
import '../settings_form.dart' show Grouped;
import 'agent_wake_panel.dart';
import 'agent_appearance.dart';
import 'agent_profile_panel.dart';
import 'sidebar_tiles.dart';

/// Which section of the phone's Agents page an agent belongs to.
enum AgentGroup { needsYou, working, recent }

/// Group an agent for the phone list: waiting on the user, busy, or recent.
AgentGroup agentGroupFor(CoordinationAgent agent, {Presence? presence}) {
  final p = presence;
  final waitingYou = p != null &&
      p.state == 'waiting' &&
      (p.detail.isEmpty || p.detail == 'user');
  final blocked = agent.tasksIn({'blocked', 'failed'});
  final needsYou = agent.externalAttention?.isNotEmpty ?? (waitingYou || blocked > 0);
  if (agent.available && needsYou) {
    return AgentGroup.needsYou;
  }
  final open = agent.tasksIn({'in_progress', 'todo'});
  if (agent.available && open > 0) {
    return AgentGroup.working;
  }
  return AgentGroup.recent;
}

final _uuidToken = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b');

/// Strip raw ids out of an agent's last-message text so the status line never
/// shows `group:<uuid>`, task uuids or other ids. A `group:` reference becomes
/// The group's title when known, otherwise it is dropped.
String cleanAgentStatusText(String text,
    {Map<String, String> groupTitles = const {}}) {
  var t = flattenMarkdown(text);
  t = t.replaceAllMapped(
      RegExp(r'\bgroup:([0-9A-Za-z][0-9A-Za-z-]*)', caseSensitive: false), (m) {
    final title = groupTitles[m[1] ?? '']?.trim() ?? '';
    return title.isEmpty ? '' : title;
  });
  t = t.replaceAll(RegExp(r'\btask\s+' + _uuidToken.pattern), '');
  t = t.replaceAll(_uuidToken, '');
  t = t
      .replaceAll(RegExp(r'\(\s*[,·]?\s*\)'), '')
      .replaceAll(RegExp(r'\(\s*,\s*'), '(')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .replaceAll(RegExp(r'\s*·\s*'), ' · ')
      .replaceAll(RegExp(r'^[\s·\-–—:,→]+'), '')
      .replaceAll(RegExp(r'[\s·\-–—:,→]+$'), '')
      .trim();
  return t;
}

/// The newest direct-thread message as a one-line preview, empty when there
/// is no useful message to show. User messages keep their "You:" direction.
String agentMessagePreview(CoordinationAgent agent,
        {Map<String, String> groupTitles = const {}}) =>
    lastMessagePreviewText(agent.lastMessage, groupTitles: groupTitles);

/// One line for a newest message: a voice note says only that, and a
/// reaction says who reacted with what ("You reacted 👍 to "okkk"").
String lastMessagePreviewText(AgentLastMessage? last,
    {Map<String, String> groupTitles = const {}}) {
  // Restart notices are the harness talking, not the agent.
  if (last == null || last.text.trim().startsWith('Snippet restarted')) {
    return '';
  }
  final reaction = last.reaction;
  if (reaction != null) {
    final who = last.fromUser ? 'You reacted' : 'Reacted';
    final on = cleanAgentStatusText(last.reactedTo, groupTitles: groupTitles);
    final emoji = messageReactionEmoji(reaction);
    return on.isEmpty ? '$who $emoji' : '$who $emoji to “$on”';
  }
  if (last.voice) return last.fromUser ? 'You: Voice note' : 'Voice note';
  final text = cleanAgentStatusText(last.text, groupTitles: groupTitles);
  return last.fromUser && text.isNotEmpty ? 'You: $text' : text;
}

/// The readable second line under an agent's name on the phone list.
String agentStatusLine(CoordinationAgent agent,
    {Presence? presence, Map<String, String> groupTitles = const {}}) {
  final last = agent.lastMessage;
  var context = agentMessagePreview(agent, groupTitles: groupTitles);
  if (agent.nextAttention case final item?) return item.label;
  if (agent.needsYouItems == null &&
      !(last?.fromUser ?? false) && context.endsWith('?')) {
    context = 'Asked: $context';
  }
  return switch (agentGroupFor(agent, presence: presence)) {
    AgentGroup.needsYou =>
      context.isEmpty ? 'Waiting on you' : 'Waiting on you · $context',
    AgentGroup.working => context.isEmpty ? 'Working' : context,
    AgentGroup.recent =>
      context.isEmpty ? (last == null ? 'No messages yet' : 'Quiet') : context,
  };
}

/// v5 row time: 'now', clock today, weekday this week, 'd MMM' older.
String agentRowTime(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  at = at.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  if (n.difference(at) < const Duration(minutes: 1)) return 'now';
  const months = [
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
  if (at.year == n.year && at.month == n.month && at.day == n.day) {
    return wallClock(at);
  }
  if (n.difference(at).inDays < 7) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[at.weekday - 1];
  }
  return '${at.day} ${months[at.month - 1]}';
}

/// Desktop row time: how long ago, as 'now', '5m', '2h', '3d', '2w', '4mo', '1y'.
String agentRowAgo(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final d = (now ?? DateTime.now()).difference(at);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  if (d.inDays < 30) return '${d.inDays ~/ 7}w';
  if (d.inDays < 365) return '${d.inDays ~/ 30}mo';
  return '${d.inDays ~/ 365}y';
}

/// The clock to sit beside [agentRowTime] when that shows only a day or date.
String agentRowClock(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  at = at.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  final today = at.year == n.year && at.month == n.month && at.day == n.day;
  return today ? '' : wallClock(at);
}

/// One agent on the phone's Agents page, in the Lead card's shape:
/// who it is, whether it is working, and its task counts.
String _nicknameLabelFor(CoordinationAgent agent) =>
    agent.nickname == null ? 'Set nickname' : 'Edit nickname';

Future<void> _promptNickname(
    BuildContext context, DaemonClient client, CoordinationAgent agent,
    {Offset? point, VoidCallback? onChanged}) async {
  final full = agent.fullName.trim().isEmpty ? agent.id : agent.fullName.trim();
  final next = await promptText(context,
      title: 'Nickname for $full',
      initial: agent.nickname ?? '',
      hint: 'Leave empty to use the name',
      anchored: true,
      point: point);
  if (next == null || next == (agent.nickname ?? '') || !context.mounted) {
    return;
  }
  try {
    await client.setAgentNickname(agent.id, next.isEmpty ? null : next);
    onChanged?.call();
  } catch (e) {
    if (context.mounted) toast(context, '$e', danger: true);
  }
}

/// Desktop right-click on an agent, in a list or on the rail. Its settings
/// live in the side panel.
Future<void> showAgentMenu(
  BuildContext context, {
  required DaemonClient client,
  required CoordinationAgent agent,
  required bool pinned,
  required VoidCallback onTogglePin,
  Offset? point,
  VoidCallback? onDelete,
  VoidCallback? onChanged,
}) async {
  final items = [
    if (!agent.isLead) ...[
      appMenuItem(
          value: 'pin',
          icon: pinned ? 'pin-off' : 'pin',
          label: pinned ? 'Unpin' : 'Pin'),
      appMenuItem(
          value: 'nickname', icon: 'edit', label: _nicknameLabelFor(agent)),
    ],
    if (onDelete != null)
      appMenuItem(
          value: 'delete', icon: 'trash', label: 'Delete agent', danger: true),
  ];
  if (items.isEmpty) return;
  final picked = await showAppMenu<String>(
    context,
    point: point,
    anchor: point == null ? context : null,
    items: items,
  );
  if (picked == 'pin') onTogglePin();
  if (picked == 'delete') onDelete?.call();
  if (picked == 'nickname' && context.mounted) {
    await _promptNickname(context, client, agent,
        point: point, onChanged: onChanged);
  }
}

class AgentCard extends StatefulWidget {
  final DaemonClient client;
  final CoordinationAgent agent;
  final VoidCallback onOpen;
  final VoidCallback? onDelete;
  final VoidCallback? onChanged;

  /// Group id → title, so `group:<id>` refs in the status line can be named.
  final Map<String, String>? groupTitles;
  final bool pinned;
  final VoidCallback? onTogglePin;

  /// Phone: the agent's sessions, for the ask or the work in its line.
  final CrewEntry? crew;

  /// Phone: the section it sits in, when the list already decided it.
  final AgentGroup? group;

  /// Desktop: draw the row on the selected surface.
  final bool selected;

  /// Desktop: the host label when a failed refresh leaves cached rows offline.
  final String? offlineHost;

  /// Desktop: whether live session sub-rows are expanded.
  final bool expanded;

  /// Desktop: whether live session sub-rows can be expanded.
  final bool expandable;

  /// Desktop: explicit user toggle for the session sub-rows.
  final VoidCallback? onToggleExpansion;

  const AgentCard({
    super.key,
    required this.client,
    required this.agent,
    required this.onOpen,
    this.onDelete,
    this.onChanged,
    this.groupTitles,
    this.pinned = false,
    this.onTogglePin,
    this.crew,
    this.group,
    this.selected = false,
    this.offlineHost,
    this.expanded = false,
    this.expandable = false,
    this.onToggleExpansion,
  });

  @override
  State<AgentCard> createState() => _AgentCardState();
}

class _AgentCardState extends State<AgentCard> {
  Future<void> _pickProfile(String name, {Offset? point}) =>
      showAgentProfileSettings(
        context,
        client: widget.client,
        agent: widget.agent,
        name: name,
        point: point,
        onChanged: widget.onChanged,
      );

  String get _nicknameLabel => _nicknameLabelFor(widget.agent);

  Future<void> _editNickname() =>
      _promptNickname(context, widget.client, widget.agent,
          onChanged: widget.onChanged);

  Future<void> _openWakes(String name, Offset? point) =>
      showAgentWakeSettings(context,
          client: widget.client,
          owner: widget.agent.id,
          name: name,
          point: point,
          onChanged: widget.onChanged);

  bool get _isPinned =>
      widget.pinned ||
      Pins.instance
          .isPinned(Pins.agent, widget.agent.id, host: widget.client.baseUrl);

  void _togglePin() {
    if (widget.onTogglePin != null) {
      widget.onTogglePin!();
    } else {
      Pins.instance
          .toggle(Pins.agent, widget.agent.id, host: widget.client.baseUrl);
    }
  }

  Future<void> _actions(Offset? point) async {
    final name = widget.agent.humanName;
    final pinned = _isPinned;
    if (kMobile) {
      showAppSheet(context,
          title: name,
          subtitle: 'Agent',
          child: SheetActions([
            if (!widget.agent.isLead)
              SheetAction(
                pinned ? 'pin-off' : 'pin',
                pinned ? 'Unpin' : 'Pin',
                () {
                  Navigator.pop(context);
                  _togglePin();
                },
                detail: pinned
                    ? 'Remove from the top of the list'
                    : 'Keep at the top of the list',
              ),
            if (!widget.agent.isLead)
              SheetAction('edit', _nicknameLabel, () {
                Navigator.pop(context);
                _editNickname();
              }, detail: 'What it is called here'),
            SheetAction('sparkles', 'Appearance', () {
              Navigator.pop(context);
              showAgentAppearance(
                  context, widget.client, widget.agent.id, name);
            }, detail: 'Avatar and colour across the app'),
            if (!widget.agent.isLead)
              SheetAction('calendar-clock', 'Wakes and reporting', () {
                Navigator.pop(context);
                _openWakes(name, null);
              }, detail: 'When it wakes and where it reports'),
            if (!widget.agent.isLead)
              SheetAction('cpu', 'Change inference profile', () {
                Navigator.pop(context);
                _pickProfile(name);
              }, detail: 'The model it runs on'),
            if (widget.onDelete != null)
              SheetAction('trash', 'Delete agent', () {
                Navigator.pop(context);
                widget.onDelete?.call();
              },
                  danger: true,
                  detail: 'Remove the agent, its identity and notes'),
          ]));
      return;
    }
    await showAgentMenu(
      context,
      client: widget.client,
      agent: widget.agent,
      point: point,
      pinned: pinned,
      onTogglePin: _togglePin,
      onDelete: widget.onDelete,
      onChanged: widget.onChanged,
    );
  }

  List<TaskItem> _tasks = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AgentCard old) {
    super.didUpdateWidget(old);
    if (old.client != widget.client || old.agent.id != widget.agent.id) _load();
  }

  Future<void> _load() async {
    if (widget.agent.taskCounts != null) return;
    final id = widget.agent.id;
    try {
      final tasks = await widget.client.tasks(agentId: id, limit: 100);
      if (mounted) setState(() => _tasks = tasks);
    } catch (_) {}
  }

  int _count(Set<TaskStatus> statuses, Set<String> keys) =>
      widget.agent.taskCounts != null
          ? widget.agent.tasksIn(keys)
          : _tasks.where((t) => statuses.contains(t.status)).length;

  /// The ask, else the session it works in, else the last message.
  String _phoneLine(
      CoordinationAgent agent, CrewEntry? crew, Presence? presence) {
    final titles = widget.groupTitles ?? const {};
    if (crew != null && crew.state != CrewState.standingBy) {
      final text = cleanAgentStatusText(crew.line, groupTitles: titles);
      if (crew.state == CrewState.working) return text;
      final kind = crew.attention?['type'];
      return kind == 'approval'
          ? 'Approval: $text'
          : kind == 'question'
              ? 'Asked: $text'
              : 'Waiting on you · $text';
    }
    final line =
        agentStatusLine(agent, presence: presence, groupTitles: titles);
    if (line == 'No messages yet' && crew?.lead != null) {
      return cleanAgentStatusText(crew!.line, groupTitles: titles);
    }
    return line;
  }

  String _lastMessageLine(CoordinationAgent agent) {
    final last = agent.lastMessage;
    if (last == null || last.text.trim().startsWith('Snippet restarted')) {
      return agent.available ? 'No messages yet' : '';
    }
    final text = cleanAgentStatusText(last.text,
        groupTitles: widget.groupTitles ?? const {});
    return last.fromUser && text.isNotEmpty ? 'You: $text' : text;
  }

  @override
  Widget build(BuildContext context) {
    final agent = widget.agent;
    final name =
        agent.humanName;
    final working = _count({TaskStatus.inProgress}, {'in_progress'});
    final last = agent.lastMessage;
    if (kMobile) {
      final presence = widget.client.presence.presenceForAgentId(agent.id);
      final crew = widget.crew;
      final group = widget.group ?? agentGroupFor(agent, presence: presence);
      final status = _phoneLine(agent, crew, presence);
      final needs = group == AgentGroup.needsYou;
      final busy = group == AgentGroup.working;
      final characterState = !agent.available
          ? AgentCharacterState.sleeping
          : needs
              ? AgentCharacterState.needs
              : busy
                  ? AgentCharacterState.working
                  : AgentCharacterState.sleeping;
      final sub = status;
      final subStyle = TeamRow.subtitleStyle();
      return TeamRow(
        tall: false,
        onTap: () {
          tapHaptic();
          widget.onOpen();
        },
        onLongPress: () {
          holdHaptic();
          _actions(null);
        },
        child: Opacity(
          opacity: agent.available ? 1 : 0.55,
          child: Row(children: [
            SizedBox.square(
              key: ValueKey('agent-avatar-${characterState.name}'),
              dimension: 40,
              child: AgentMochi(agent.id,
                  size: 40, state: characterState, badge: needs ? '?' : null),
            ),
            SizedBox(width: S.of(14)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TeamRow.titleStyle(
                              agent.available ? AppColors.fg1 : AppColors.fg3)),
                    ),
                    if (_isPinned) ...[
                      SizedBox(width: S.s6),
                      AppIcon('pin', size: 14, color: AppColors.fg3),
                    ],
                  ]),
                  SizedBox(height: S.of(1)),
                  Row(children: [
                    if (busy) ...[
                      Container(
                        key: const ValueKey('agent-working-dot'),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: AppColors.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: S.of(7)),
                    ],
                    Flexible(
                      child: Text.rich(markdownPreviewSpan(sub, subStyle),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ]),
                ],
              ),
            ),
            SizedBox(width: S.s8),
            AppIcon('chevron-right', size: 16, color: AppColors.fg3),
          ]),
        ),
      );
    }
    final ring = agent.available &&
        (widget.group != null
            ? widget.group == AgentGroup.working
            : working > 0);
    final presence = widget.client.presence.presenceForAgentId(agent.id);
    final group = widget.group ?? agentGroupFor(agent, presence: presence);
    // Desktop agent rows carry state but no needs-you count/badge; session
    // surfaces own that attention signal.
    final needs =
        kMobile && (group == AgentGroup.needsYou || agent.needsYouCount > 0);
    final crew = widget.crew;
    // Desktop previews the thread's last message, never a presence detail.
    // Desktop marks a direct ask with an amber dot and shows the ask itself,
    // so it is visible without a Home page.
    final asking = !kMobile &&
        (crew?.state == CrewState.needsYou || agent.needsYouCount > 0);
    var line2 = kMobile || crew?.state == CrewState.needsYou
        ? _phoneLine(agent, crew, presence)
        : _lastMessageLine(agent);
    final running = !needs &&
        agent.available &&
        (crew?.state == CrewState.working ||
            ring ||
            agent.tasksIn({'in_progress'}) > 0);
    final offline = widget.offlineHost?.trim().isNotEmpty ?? false;
    final statusKind = offline
        ? AgentRowStatusKind.offline
        : needs
            ? AgentRowStatusKind.needsYou
            : running
                ? AgentRowStatusKind.running
                : AgentRowStatusKind.idle;
    if (kMobile && !agent.available) line2 = 'Wakes when you send';
    return AgentRowShell(
      selected: widget.selected,
      onTap: widget.onOpen,
      onLongPress: () {
        holdHaptic();
        _actions(null);
      },
      onSecondaryTapUp: (d) => _actions(d.globalPosition),
      avatar: AgentMochi(agent.id, size: 28),
      working: running,
      name: name,
      pinned: _isPinned,
      preview: line2,
      needs: needs,
      statusKind: statusKind,
      needsCount: agent.needsYouCount > 0 ? agent.needsYouCount : (needs ? 1 : 0),
      asking: asking,
      unread: last?.unread ?? false,
      offlineHost: widget.offlineHost,
      expanded: widget.expanded,
      expandable: widget.expandable,
      onToggleExpansion: widget.onToggleExpansion,
    );
  }
}

enum AgentRowStatusKind {
  running,
  error,
  rateLimited,
  offline,
  paused,
  needsYou,
  idle,
}

/// Desktop sidebar row for an agent or Lead: a 22 px portrait, name and time
/// at the 32 px pitch.
class AgentRowShell extends StatefulWidget {
  const AgentRowShell({
    super.key,
    required this.avatar,
    required this.name,
    required this.preview,
    required this.onTap,
    this.time = '',
    this.timeDetail = '',
    this.dot,
    this.dotKey,
    this.needs = false,
    this.selected = false,
    this.working = false,
    this.dim = false,
    this.pinned = false,
    this.trailing,
    this.stateIcon,
    this.onLongPress,
    this.onSecondaryTapUp,
    this.wideAvatar = false,
    this.compact,
    this.tint,
    this.avatarFor,
    this.statusKind,
    this.needsCount = 0,
    this.asking = false,
    this.unread = false,
    this.offlineHost,
    this.expanded = false,
    this.expandable = false,
    this.onToggleExpansion,
  });

  /// Draws the whole 28x22 slot, given the row's backdrop colour for rings.
  final Widget Function(Color backdrop)? avatarFor;

  final Widget avatar;

  /// The character's colour; when set the avatar sits on a lit tile.
  final Color? tint;

  /// Draws the avatar unplated in a 36x22 box spilling past the 28 px slot,
  /// so a group's side-by-side faces stay full size while names line up.
  final bool wideAvatar;

  /// Desktop Agents-list rows are one line at the 32 pt pitch. Null lets the
  /// row decide: one line unless it asks you something, is unread or stuck.
  final bool? compact;
  final String name;
  final String preview;
  final String time;

  /// Smaller clock after a day-only [time], e.g. "Sat" then "4:12 pm".
  final String timeDetail;
  final Color? dot;
  final Key? dotKey;
  final bool needs;
  final bool selected;

  /// Desktop: equaliser bars take the time slot while work is under way.
  final bool working;
  final bool dim;
  final bool pinned;
  final Widget? trailing;

  /// Desktop: the one state mark at the right edge (spinner, hand or moon).
  final Widget? stateIcon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;

  /// The row's one explicit state. Null falls back to the legacy booleans so
  /// older callers keep their meaning.
  final AgentRowStatusKind? statusKind;
  final int needsCount;

  /// Desktop: the agent has asked you something directly (amber dot).
  final bool asking;
  final bool unread;
  final String? offlineHost;

  /// Desktop: explicit expansion affordance for live session sub-rows.
  final bool expanded;
  final bool expandable;
  final VoidCallback? onToggleExpansion;

  @override
  State<AgentRowShell> createState() => _AgentRowShellState();
}

class _AgentRowShellState extends State<AgentRowShell> {
  bool _hover = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'agent-row-${widget.name}')
      ..addListener(_focusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  AgentRowStatusKind get _kind {
    final k = widget.statusKind ??
        (widget.needs
            ? AgentRowStatusKind.needsYou
            : widget.working
                ? AgentRowStatusKind.running
                : AgentRowStatusKind.idle);
    // Desktop agent rows carry no needs-you count; the Sessions inbox does.
    if (!kMobile && k == AgentRowStatusKind.needsYou) {
      return widget.working
          ? AgentRowStatusKind.running
          : AgentRowStatusKind.idle;
    }
    return k;
  }

  void _open({bool newTab = false}) {
    if (newTab) {
      middleClickOpen = true;
      widget.onTap();
      middleClickOpen = false;
    } else {
      widget.onTap();
    }
  }

  KeyEventResult _keyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    _open(newTab: keys.isMetaPressed || keys.isControlPressed);
    return KeyEventResult.handled;
  }

  String get _statusText => widget.preview.trim();

  Widget _desktopRow(BuildContext context) {
    final focused = _focusNode.hasFocus;
    final fill = focused
        ? AppColors.sidebarFocus
        : widget.selected
            ? sidebarSelectedPlate()
            : _hover
                ? AppColors.hoverPlate
                : Colors.transparent;
    final still = reduceMotion(context);
    final kind = _kind;
    final offline = kind == AgentRowStatusKind.offline;
    // Each agent reads like a conversation: name and time, then its latest
    // line. A row with nothing to say keeps to one line.
    final compact = widget.compact ??
        (_statusText.isEmpty &&
            !(widget.asking ||
                widget.unread ||
                kind == AgentRowStatusKind.error ||
                kind == AgentRowStatusKind.rateLimited ||
                kind == AgentRowStatusKind.paused));
    // The sidebar: titles a step below white, metadata well back.
    final nameColor = offline
        ? AppColors.fg3
        : widget.selected
            ? AppColors.fg1
            : sidebarTitleInk();
    final metaInk = sidebarMetaInk();
    final statusStyle = sans(12,
        height: 15 / 12, color: widget.unread ? AppColors.fg2 : metaInk);

    // Every row in the auto list keeps a 30 px face, so names line up
    // whether or not a row shows its preview line.
    final small = widget.compact == true;
    Widget avatar = widget.avatar;
    final face = small ? 22.0 : 30.0;
    if (avatar is AgentMochi && avatar.size != face) {
      avatar = AgentMochi(avatar.agentId,
          size: face, state: avatar.state, badge: avatar.badge);
    } else if (avatar is AgentCluster && avatar.size != face) {
      avatar = AgentCluster(ids: avatar.ids, size: face, count: avatar.count);
    }
    if (offline) {
      avatar = ColorFiltered(
        colorFilter: ColorFilter.mode(
            AppColors.panelBg.withValues(alpha: 0.6), BlendMode.srcATop),
        child: avatar,
      );
    }

    final statusChildren = <Widget>[
      if (kind == AgentRowStatusKind.error ||
          kind == AgentRowStatusKind.rateLimited) ...[
        AppIcon('x', size: 10, color: AppColors.fg2),
        const SizedBox(width: 5),
      ] else if (kind == AgentRowStatusKind.paused) ...[
        AppIcon('pause', size: 10, color: AppColors.fg3),
        const SizedBox(width: 5),
      ],
      Expanded(
        child: Text(_statusText,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: statusStyle),
      ),
      if (widget.unread) ...[
        const SizedBox(width: 6),
        Container(
          key: const ValueKey('agent-unread'),
          width: 6,
          height: 6,
          decoration:
              BoxDecoration(color: AppColors.fg1, shape: BoxShape.circle),
        ),
      ],
    ];

    // Live state rides on the avatar: running is a green dot, unread a count.
    Widget? mark;
    if (widget.asking && !offline) {
      mark = Container(
        key: const ValueKey('agent-ask-dot'),
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: AppColors.run,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.windowChrome, width: 2),
        ),
      );
    } else if (kind == AgentRowStatusKind.running) {
      mark = Container(
        key: const ValueKey('agent-live-dot'),
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: AppColors.ok,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.windowChrome, width: 2),
        ),
      );
    }
    final titleLine = ConstrainedBox(
      constraints: BoxConstraints(minHeight: compact ? 22 : 16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Text(widget.name,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: sans(kMobile ? 13.5 : 13,
                  weight: widget.unread ? FontWeight.w600 : FontWeight.w500,
                  height: compact ? 18 / 13 : 16 / 13,
                  color: nameColor)),
        ),
        if (compact && widget.unread) ...[
          const SizedBox(width: 6),
          Container(
            key: const ValueKey('agent-unread'),
            width: 6,
            height: 6,
            decoration:
                BoxDecoration(color: AppColors.fg1, shape: BoxShape.circle),
          ),
        ],
        if (widget.time.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(widget.time,
              maxLines: 1,
              style:
                  sans(11.5, height: 16 / 11.5, color: metaInk, tabular: true)),
        ],
        if (widget.expandable) ...[
          const SizedBox(width: 2),
          GestureDetector(
            key: const ValueKey('agent-expansion-toggle'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onToggleExpansion,
            child: SizedBox(
              width: 20,
              height: 16,
              child: Center(
                child: DisclosureChevron(
                  open: widget.expanded,
                  size: 12,
                  color: AppColors.fg3,
                ),
              ),
            ),
          ),
        ],
      ]),
    );
    // A row with no status line centres its title against the avatar instead
    // of leaving an empty second line.
    final single = !compact &&
        _statusText.isEmpty &&
        !widget.unread &&
        kind != AgentRowStatusKind.error &&
        kind != AgentRowStatusKind.rateLimited &&
        kind != AgentRowStatusKind.paused;
    final row = AnimatedContainer(
      duration: still ? Duration.zero : Motion.quick,
      curve: Motion.enter,
      clipBehavior: Clip.antiAlias,
      // Inset plus inner padding keeps the avatar on the 16 pt sidebar edge.
      padding: EdgeInsets.symmetric(
          horizontal: 16 - kSidebarRowInset, vertical: compact ? 4 : 7),
      decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(R.of(kSidebarRowRadius))),
      child: Stack(children: [
        Row(
            crossAxisAlignment: compact || single
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: face,
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(child: avatar),
                  if (mark != null)
                    Positioned(right: -1, bottom: -1, child: mark),
                ]),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: compact || single
                    ? titleLine
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        titleLine,
                        const SizedBox(height: 3),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 15),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: statusChildren),
                        ),
                      ]),
              ),
            ]),
        if (focused)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: AppColors.fg1),
          ),
      ]),
    );

    return Tooltip(
      message: widget.name,
      waitDuration: const Duration(milliseconds: 600),
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: _keyEvent,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: kSidebarRowInset, vertical: 1),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            cursor: SystemMouseCursors.click,
            child: Listener(
              onPointerDown: (e) {
                if (e.kind == PointerDeviceKind.mouse &&
                    e.buttons & kMiddleMouseButton != 0) {
                  _open(newTab: true);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _open,
                onLongPress: widget.onLongPress,
                onSecondaryTapUp: widget.onSecondaryTapUp,
                child: row,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _legacyRow(BuildContext context) {
    final fill = widget.selected
        ? AppColors.surface3
        : _hover
            ? AppColors.fg1.withValues(alpha: 0.07)
            : Colors.transparent;
    final ring = Color.alphaBlend(fill, AppColors.windowBg);
    final still = reduceMotion(context);
    final tiled = !kMobile &&
        (widget.avatarFor != null ||
            (widget.tint != null && !widget.wideAvatar));
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (e) {
          if (!kMobile &&
              e.kind == PointerDeviceKind.mouse &&
              e.buttons & kMiddleMouseButton != 0) {
            middleClickOpen = true;
            widget.onTap();
            middleClickOpen = false;
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onSecondaryTapUp: widget.onSecondaryTapUp,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 1),
            child: AnimatedContainer(
              duration: still ? Duration.zero : Motion.quick,
              curve: Motion.enter,
              padding: EdgeInsets.symmetric(
                  horizontal: 8, vertical: kMobile ? 6 : 5.5),
              decoration: BoxDecoration(
                  color: fill, borderRadius: BorderRadius.circular(R.of(8))),
              child: Opacity(
                opacity: widget.dim ? 0.55 : 1,
                // One line: avatar, name and last-message time; the avatar dot
                // and the trailing mark carry the state.
                child: Row(children: [
                  // Lit tiles: a 20px slot flush with the header, 10px to the
                  // name, as in the reference; plates keep the 28px slot.
                  SizedBox(
                    width: tiled || !kMobile ? rowAvatarSize(34) : 28,
                    height: tiled ? rowAvatarSize(34) : 22,
                    child: Stack(clipBehavior: Clip.none, children: [
                      if (widget.avatarFor != null)
                        Positioned.fill(child: widget.avatarFor!(ring))
                      else if (widget.tint != null && !widget.wideAvatar)
                        Positioned.fill(
                            child: LitTile(widget.tint!, widget.avatar))
                      else if (widget.wideAvatar)
                        Positioned(
                          left: -4,
                          top: 0,
                          width: 36,
                          height: 22,
                          child: widget.avatar,
                        )
                      else
                        Positioned(
                          left: 3,
                          top: 0,
                          width: 22,
                          height: 22,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(R.of(6)),
                            child: ColoredBox(
                                color: AppColors.surface2,
                                child: FittedBox(child: widget.avatar)),
                          ),
                        ),
                      if (widget.dot != null && kMobile)
                        Positioned(
                          right: 1,
                          bottom: -2,
                          child: Container(
                            key: widget.dotKey,
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: widget.dot,
                              shape: BoxShape.circle,
                              border: Border.all(color: ring, width: 2),
                            ),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Row(children: [
                      Flexible(
                        child: Text(widget.name,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: kMobile
                                ? sans(13,
                                    weight: FontWeight.w500,
                                    color: widget.needs
                                        ? AppColors.fg1
                                        : AppColors.fg2)
                                : sans(14, color: AppColors.fg1)),
                      ),
                      if (widget.pinned) ...[
                        const SizedBox(width: 6),
                        AppIcon('pin', size: 11, color: AppColors.fg3),
                      ],
                    ]),
                  ),
                  if (widget.trailing != null) ...[
                    const SizedBox(width: 6),
                    widget.trailing!,
                  ],
                  // Last at the edge so the state marks form one column.
                  if (!kMobile) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                        width: 16,
                        height: 16,
                        child: Center(child: widget.stateIcon)),
                  ] else if (widget.time.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text.rich(
                        TextSpan(children: [
                          TextSpan(text: widget.time),
                          if (widget.timeDetail.isNotEmpty)
                            TextSpan(
                                text: ' ${widget.timeDetail}',
                                style: sans(10,
                                    color: AppColors.fg3,
                                    tabular: true)),
                        ]),
                        maxLines: 1,
                        style: kMobile
                            ? sans(11, color: AppColors.fg3, tabular: true)
                            : sans(12.5, color: AppColors.fg3, tabular: true)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      kMobile ? _legacyRow(context) : _desktopRow(context);
}

/// A small accent dot breathing at an avatar's corner while its agent works.
class WorkingRing extends StatefulWidget {
  const WorkingRing({super.key});

  @override
  State<WorkingRing> createState() => _WorkingRingState();
}

class _WorkingRingState extends State<WorkingRing> {
  final _pulse = AmbientLoop(const Duration(milliseconds: 1100), reverse: true);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pulse.bind(context);
    if (reduceMotion(context)) {
      _pulse.stop(at: 1);
    } else {
      _pulse.start();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          painter: _PulseDotPainter(_pulse, AppColors.accent, AppColors.bg),
        ),
      );
}

class _PulseDotPainter extends CustomPainter {
  _PulseDotPainter(this.t, this.color, this.ground) : super(repaint: t);

  final Animation<double> t;
  final Color color;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (size.width * 0.14).clamp(2.5, 5.0).toDouble();
    final c = Offset(size.width - r, size.height - r);
    // A ground-coloured rim keeps the dot legible on any avatar.
    canvas.drawCircle(c, r + 1.5, Paint()..color = ground);
    canvas.drawCircle(
        c, r, Paint()..color = color.withValues(alpha: 0.45 + 0.55 * t.value));
  }

  @override
  bool shouldRepaint(_PulseDotPainter old) =>
      old.color != color || old.ground != ground;
}

/// Desktop sidebar row: 60px, radius 14, 2px gap, selected on the row surface.
class DeskRow extends StatelessWidget {
  const DeskRow({
    super.key,
    required this.avatar,
    required this.title,
    required this.subtitle,
    this.time = '',
    this.trailing,
    this.selected = false,
    this.dim = false,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapUp,
    this.plate = true,
  });

  final Widget avatar;

  /// False draws [avatar] bare, e.g. a group's stacked members.
  final bool plate;
  final Widget title;
  final Widget subtitle;
  final String time;
  final Widget? trailing;
  final bool selected;
  final bool dim;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;

  static TextStyle nameStyle([Color? c]) =>
      sans(13, weight: W.label, color: c ?? AppColors.fg1);
  static TextStyle previewStyle() =>
      sans(12, height: 16 / 12, color: AppColors.fg3);

  @override
  Widget build(BuildContext context) => GestureDetector(
        onSecondaryTapUp: onSecondaryTapUp,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            color: selected ? C7.row : Colors.transparent,
            borderRadius: BorderRadius.circular(R.of(10)),
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              borderRadius: BorderRadius.circular(R.of(10)),
              hoverColor: C7.row.withValues(alpha: 0.5),
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Opacity(
                    opacity: dim ? 0.55 : 1,
                    child: Row(children: [
                      plate
                          ? Container(
                              width: 28,
                              height: 28,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle, color: Grouped.plate),
                              alignment: Alignment.center,
                              child: avatar,
                            )
                          : SizedBox.square(
                              dimension: 28,
                              child: OverflowBox(
                                  maxWidth: 36, maxHeight: 36, child: avatar)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Expanded(child: title),
                                  if (time.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Text(time,
                                        maxLines: 1,
                                        style: sans(11,
                                            color: AppColors.fg3,
                                            tabular: true)),
                                  ],
                                ]),
                            const SizedBox(height: 2),
                            Row(children: [
                              Expanded(child: subtitle),
                              if (trailing != null) ...[
                                const SizedBox(width: 8),
                                trailing!,
                              ],
                            ]),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Phone grouped rows: each row its own surface on the page, 2px apart, the
/// group rounded 20 at its ends and 4 inside.
class TeamRows extends StatelessWidget {
  const TeamRows({super.key, required this.children});

  final List<Widget> children;

  static const ends = 20.0;
  static const inner = 4.0;

  @override
  Widget build(BuildContext context) {
    final n = children.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(i == 0 ? ends : inner),
              bottom: Radius.circular(i == n - 1 ? ends : inner),
            ),
            child: ColoredBox(color: TeamRow.surface, child: children[i]),
          ),
        ],
      ],
    );
  }
}

/// One row inside [TeamRows]: min 64 (76 when tall), padding 12/16.
class TeamRow extends StatelessWidget {
  const TeamRow({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.tall = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool tall;

  static Color get surface => AppColors.surface3;

  static TextStyle titleStyle([Color? c]) =>
      sans(17, height: 22 / 17, color: c ?? AppColors.fg1);

  static TextStyle subtitleStyle([Color? c]) =>
      sans(15, height: 20 / 15, color: c ?? AppColors.fg3);

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          splashFactory: NoSplash.splashFactory,
          highlightColor: AppColors.hover,
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tall ? 76 : 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Align(alignment: Alignment.centerLeft, child: child),
            ),
          ),
        ),
      );
}

/// Squarish tile in the character's colour, lit from the top left.
class LitTile extends StatelessWidget {
  const LitTile(this.tint, this.avatar, {super.key, this.ring});
  final Color tint;
  final Widget avatar;

  /// Cut-out ring in the backdrop colour, for a tile overlapping another.
  final Color? ring;

  /// An agent's character on its lit tile; plain plate until colours load.
  static Widget agent(String id, {double size = 22, Color? ring}) {
    final tint = agentTintFor(id);
    final face = AgentMochi(id, size: size);
    return SizedBox(
      width: size,
      height: size,
      child: tint == null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(size * 0.27),
              child: ColoredBox(
                  color: AppColors.surface2, child: FittedBox(child: face)))
          : LitTile(tint, face, ring: ring),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = HSLColor.fromColor(tint);
    final light = h
        .withSaturation(h.saturation.clamp(0.0, 0.70))
        .withLightness(0.42)
        .toColor();
    final deep = h
        .withSaturation(h.saturation.clamp(0.0, 0.60))
        .withLightness(0.16)
        .toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: ring == null ? null : Border.all(color: ring!, width: 2),
        gradient: RadialGradient(
          center: const Alignment(-0.36, -0.44),
          radius: 1.0,
          colors: [light, deep],
          stops: const [0, 0.75],
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(1, 2, 1, 0),
          child: FittedBox(child: avatar),
        ),
      ),
    );
  }
}

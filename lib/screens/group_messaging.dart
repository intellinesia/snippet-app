import '../error_text.dart';
import '../desk/reader/picture_stack.dart' show StackItem;
import '../desk/reader/artifact_stack.dart' show ArtifactStack, PhoneArtifactRow;
import '../media_views.dart' show openMedia;
import '../chat/desk_reply_box.dart';
import '../desk_prefs.dart' show ChatMeasure;
import '../connection_strip.dart';
import '../plain_error.dart';
import '../quiet.dart' show QuietHand;
import 'dart:async';
import 'dart:convert';

import '../chat/chat_info.dart' show GroupInfoPanel, showGroupInfo;
import '../motion.dart' show TabShown;
import '../motion_routes.dart';
import 'package:flutter/material.dart';
import '../chat/open_cards.dart';
import '../mobile_kit.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../chat/message_items.dart' show visibleMessageWords;
import '../composer/message_item_strip.dart';
import '../open_threads/open_thread.dart' show RequestKeys;
import '../open_threads/track_message.dart';
import '../chat/choices.dart';
import '../composer/chat_composer.dart';
import '../composer/composer_attachments.dart';
import '../composer/thread_composer_kit.dart';
import '../composer/voice_note.dart';
import '../drafts.dart';
import '../desk/reader/reader_focus.dart';
import '../desk/reader/reader_header.dart';
import '../desk/reader/reader_bubble.dart';
import '../desk/reader/reader_post.dart';
import '../desk/reader/reader_search.dart';
import '../desktop_pick.dart';
import '../markdown_preview.dart';
import '../chat/message_body.dart';
import '../chat/reply_focus.dart';
import '../chat/quiet_marks.dart';
import '../chat/run_glass.dart' show PhoneRunTag;
import '../desk/reader/work_log.dart' show RunTag;
import '../tool_activity.dart' show ToolStep;
import '../chat/message_info.dart';
import '../chat/model/classify_thread.dart';
import '../envelope.dart' show stripHarnessEnvelopes;
import '../chat/group_post.dart';
import '../chat/signal_row.dart' show prettyModel, prettyProvider, profileMeta;
import '../message_reactions.dart';
import '../models.dart';
import '../chat/anchored_scroll.dart';
import '../chat/message_enter.dart';
import '../chat/send_flight.dart';
import '../mochi.dart';
import '../panel.dart';
import '../platform.dart';
import '../presence.dart';
import '../swr.dart';
import '../glass.dart' show StatusInset;
import '../theme.dart';
import '../widgets.dart';
import '../chat/agent_cluster.dart';
import '../chat/chat_style.dart';
import '../chat/group_notice.dart';
import '../chat/stage_bar.dart';
import '../chat/draft_sink.dart';
import '../chat/stage_header.dart';
import '../chat/run_head.dart';
import '../chat/unread_divider.dart';
import '../chat/chat_empty_intro.dart';
import 'agent_card.dart' show AgentRowShell, LitTile, TeamRow, agentRowTime;
import '../chat/decided_card.dart' show DecidedCard;
import 'agent_thread_cards.dart' show agentThreadEventCard, artifactStackPart;
import 'tasks/tasks_panel.dart' show openTasksPage, openTaskCountFor;
import '../tap_detector.dart';
import '../chat/unsend.dart';
import '../chat/unsend_action.dart';
import '../clock.dart';
import '../fill_decoration.dart';

/// The post a group message quotes. The server stores `in_reply_to`; local
/// echoes may carry the direct-thread `reply_to` too.
String? groupReplyTo(CoordinationEvent e) {
  final raw = e.payload['in_reply_to'];
  if (raw is String && raw.isNotEmpty) return raw;
  return e.replyTo;
}

/// An `@token` in a group message: the boundary keeps `mail@fable` from
/// counting as a mention.
final RegExp _mentionToken =
    RegExp(r'(?:^|[\s(\[{])@([A-Za-z0-9][A-Za-z0-9_-]*)');

/// The `@id` tokens in [body] that name a member or `everyone`, in order.
List<String> extractGroupMentions(String body, Set<String> memberIds) {
  final out = <String>[];
  for (final m in _mentionToken.allMatches(body)) {
    final id = m.group(1)!;
    if ((memberIds.contains(id) || id == 'everyone') && !out.contains(id)) {
      out.add(id);
    }
  }
  return out;
}

/// The `@query` fragment ending at the cursor, for the completion list.
({int start, String query})? mentionQueryAt(String text, int cursor) {
  if (cursor <= 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final at = before.lastIndexOf('@');
  if (at < 0) return null;
  if (at > 0 && !' \t\n([{'.contains(before[at - 1])) return null;
  final query = before.substring(at + 1);
  if (query.isNotEmpty && !RegExp(r'^[A-Za-z0-9_-]*$').hasMatch(query)) {
    return null;
  }
  return (start: at, query: query);
}

/// Tokens agents use to mention the user.
const _humanMentions = {'human'};

/// Text spans for a group message: `@member`, `@everyone` and `@human` in
/// accent.
List<TextSpan> groupMentionSpans(String text, Set<String> memberIds) {
  final spans = <TextSpan>[];
  var at = 0;
  for (final m in _mentionToken.allMatches(text)) {
    final id = m.group(1)!;
    if (!memberIds.contains(id) &&
        id != 'everyone' &&
        !_humanMentions.contains(id.toLowerCase())) {
      continue;
    }
    final tokenStart = m.end - id.length - 1;
    if (tokenStart > at) {
      spans.add(TextSpan(text: text.substring(at, tokenStart)));
    }
    spans.add(TextSpan(
      text: text.substring(tokenStart, m.end),
      style: TextStyle(color: AppColors.accent, fontWeight: W.label),
    ));
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}

final RegExp _codeSegment = RegExp(r'```[\s\S]*?(?:```|$)|`[^`\n]*`');
final RegExp _listLine = RegExp(r'^ {0,3}(?:[-*+]|\d{1,9}[.)])\s+');
final RegExp _listContinuationLine = RegExp(r'^(?: {2,}|\t)\S');
final RegExp _fenceLine = RegExp(r'^(`{3,}|~{3,})');

String _separateChatMarkdownLists(String text) {
  final out = <String>[];
  var inFence = false;
  var fenceChar = '';
  var fenceLen = 0;
  var inList = false;

  void blankBefore() {
    if (out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
  }

  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    final fence = _fenceLine.firstMatch(trimmed);
    if (fence != null) {
      final run = fence.group(1)!;
      if (!inFence) {
        if (inList) blankBefore();
        inList = false;
        inFence = true;
        fenceChar = run[0];
        fenceLen = run.length;
      } else if (run[0] == fenceChar &&
          run.length >= fenceLen &&
          trimmed.substring(run.length).trim().isEmpty) {
        inFence = false;
      }
      out.add(line);
      continue;
    }
    if (inFence) {
      out.add(line);
      continue;
    }
    if (trimmed.isEmpty) {
      inList = false;
      out.add(line);
      continue;
    }
    final isList = _listLine.hasMatch(line);
    final isContinuation = !isList && _listContinuationLine.hasMatch(line);
    if (isList) {
      if (!inList) blankBefore();
      inList = true;
    } else if (inList && !isContinuation) {
      blankBefore();
      inList = false;
    }
    out.add(line);
  }
  return out.join('\n');
}

String groupBubbleMarkdown(String body, Set<String> memberIds) =>
    groupMarkdownWithMentions(_separateChatMarkdownLists(body), memberIds);

/// [body] as markdown with member `@id` mentions bolded, leaving code alone.
String groupMarkdownWithMentions(String body, Set<String> memberIds) {
  String bold(String text) => [
        for (final s in groupMentionSpans(text, memberIds))
          s.style == null ? s.text! : '**${s.text}**',
      ].join();
  final out = StringBuffer();
  var at = 0;
  for (final m in _codeSegment.allMatches(body)) {
    out
      ..write(bold(body.substring(at, m.start)))
      ..write(m[0]);
    at = m.end;
  }
  out.write(bold(body.substring(at)));
  return out.toString();
}

String groupMemberName(GroupMember m, Map<String, CoordinationAgent> agents) {
  if (m.isHuman) return 'You';
  return agents[m.id]?.humanName ?? agentIdTitle(m.id);
}

/// The one-line status a group header or sidebar row shows for live work:
/// the turn holder on a task room. Receipts carry delivery state; the removed
/// `replying` field must not be presented as typing.
String? groupActivityStatus(
    GroupSummary group, String Function(String id) nameOf) {
  final turn = group.turnAgent;
  // With one agent on the task the turn is never in question.
  if (turn != null && turn.isNotEmpty && group.agentIds.length > 1) {
    return '${nameOf(turn)} has the turn';
  }
  return null;
}

/// Open a group thread, the same way openAgentThread opens a direct one.
Future<void> openGroupThread(
  BuildContext context, {
  required DaemonClient client,
  required GroupSummary group,
  String? focusEventId,
}) async {
  if (kMobile) {
    Widget page(BuildContext _) => GroupThreadScreen(
          client: client,
          group: group,
          focusEventId: focusEventId,
          onClose: () => Navigator.pop(context),
        );
    await Navigator.of(context)
        .push<void>(AppPageRoute<void>(grow: true, builder: page));
    return;
  }
  void Function()? reloadGroup;
  presentScreen(
    context,
    style: PanelStyle.drawer,
    purpose: ShellPanelPurpose.conversation,
    panelId: 'group:${group.id}',
    originClient: client,
    maxWidth: 720,
    maxHeight: 720,
    title: group.title.trim().isEmpty ? 'Group' : group.title.trim(),
    iconAgentIds: group.agentIds,
    sidePanel: (ctx, closeTab) => GroupInfoPanel(
      key: ValueKey('group-info-${group.id}'),
      client: client,
      group: group,
      docked: true,
      onOpenTasks: () =>
          openTasksPage(ctx, client, agentIds: group.agentIds.toSet()),
      onChanged: () => reloadGroup?.call(),
      onClose: closeTab,
    ),
    builder: (_, close) => GroupThreadScreen(
      client: client,
      group: group,
      focusEventId: focusEventId,
      onClose: close,
      registerGroupReload: (reload) => reloadGroup = reload,
      showBack: false,
    ),
  );
}

/// Confirm, then delete the group. Returns whether it was deleted.
Future<bool> confirmDeleteGroup(
    BuildContext context, DaemonClient client, GroupSummary group) async {
  final name = group.title.trim().isEmpty ? 'this group' : group.title.trim();
  final ok = await confirmAction(context,
      title: 'Delete $name?',
      body: 'This removes the group chat and its messages for everyone in it. '
          'The agents stay. This can\'t be undone.',
      confirmLabel: 'Delete group',
      typedName: group.title.trim().isEmpty ? null : name);
  if (!ok || !context.mounted) return false;
  try {
    await client.deleteGroup(group.id);
    if (context.mounted) toast(context, 'Deleted $name');
    return true;
  } catch (e) {
    if (context.mounted) toast(context, thrownText(e), danger: true);
    return false;
  }
}

/// Create a group chat, then open it. Returns the group, or null if cancelled.
Future<GroupSummary?> createAndOpenGroup(
    BuildContext context, DaemonClient client,
    {BuildContext? anchorContext}) async {
  final group = await showCreateGroupSheet(context,
      client: client, anchorContext: anchorContext);
  if (group == null || !context.mounted) return null;
  final entry = client.swr.entry<List<GroupSummary>>('groups');
  entry.revalidate(client.groups, force: true);
  await openGroupThread(context, client: client, group: group);
  entry.revalidate(client.groups, force: true);
  return group;
}

class GroupRow extends StatelessWidget {
  const GroupRow(
      {super.key,
      required this.group,
      required this.onTap,
      this.onLongPress,
      this.pinned = false,
      this.needsYou = false,
      this.nameOf});

  final GroupSummary group;
  final bool pinned;

  /// Any member is waiting on you: the one amber mark on the row.
  final bool needsYou;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Resolves an agent id to a display name for the activity status line.
  final String Function(String id)? nameOf;

  @override
  Widget build(BuildContext context) {
    final agents = group.agentIds;
    final name = group.title.trim().isEmpty ? 'Group' : group.title.trim();
    final members = group.members.length;
    final line = [
      '$members ${members == 1 ? 'member' : 'members'}',
      if (group.lead != null) 'lead ${group.lead}',
    ].join(' · ');
    final nameOf = this.nameOf;
    final status = nameOf == null ? null : groupActivityStatus(group, nameOf);
    final sub = status ?? group.preview ?? line;
    final shown = agents.take(4).toList();
    final unread = group.unread;
    if (kMobile) {
      final at = DateTime.tryParse(group.lastEventAt ?? '')?.toLocal();
      final time = agentRowTime(at);
      // Same shape as the agent rows it sits among on the Agents tab.
      final subStyle = TeamRow.subtitleStyle(unread > 0 ? AppColors.fg2 : null);
      return TeamRow(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Row(children: [
          SizedBox.square(
            dimension: 40,
            child: shown.isEmpty
                ? Center(
                    child: AppIcon('users', size: 22, color: AppColors.fg3))
                : AgentCluster(ids: agents, size: 40),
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
                        style: TeamRow.titleStyle()),
                  ),
                  if (pinned) ...[
                    SizedBox(width: S.s6),
                    AppIcon('pin', size: 14, color: AppColors.fg3),
                  ],
                ]),
                SizedBox(height: S.of(1)),
                Row(children: [
                  Flexible(
                    child: Text.rich(markdownPreviewSpan(sub, subStyle),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  if (time.isNotEmpty)
                    Text(', $time', maxLines: 1, style: subStyle),
                ]),
              ],
            ),
          ),
          SizedBox(width: S.s8),
          AppIcon('chevron-right', size: 16, color: AppColors.fg3),
        ]),
      );
    }
    // Same single line as the agent rows above it.
    return AgentRowShell(
      onTap: onTap,
      onLongPress: onLongPress,
      avatar: shown.isEmpty
          ? const Center(child: AppIcon('users', size: 14))
          : shown.length == 1
              ? AgentMochi(shown.first, size: 28)
              : SizedBox(
                  width: 36,
                  height: 22,
                  // Bare characters, no disc behind each.
                  child: Stack(children: [
                    AgentMochi(shown[0], size: 22),
                    Positioned(left: 14, child: AgentMochi(shown[1], size: 22)),
                  ]),
                ),
      wideAvatar: shown.length > 1,
      // Desktop: two overlapping lit tiles, plus a count past two.
      avatarFor: kMobile || shown.length < 2
          ? null
          : (backdrop) => Stack(clipBehavior: Clip.none, children: [
                Positioned(
                    left: 0,
                    top: 1,
                    child:
                        LitTile.agent(shown[0], size: rowAvatarSize(34) - 2)),
                Positioned(
                    left: 9,
                    top: 1,
                    child: LitTile.agent(shown[1],
                        size: rowAvatarSize(34) - 2, ring: backdrop)),
                if (agents.length > 2)
                  Positioned(
                    right: -8,
                    bottom: -3,
                    child: Container(
                      height: 12,
                      constraints: const BoxConstraints(minWidth: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surface3,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: backdrop, width: 1.5),
                      ),
                      child: Text('+${agents.length - 2}',
                          style: sans(8,
                              weight: FontWeight.w500, color: AppColors.fg2)),
                    ),
                  ),
              ]),
      tint: kMobile || shown.length != 1 ? null : agentTintFor(shown.first),
      name: name,
      pinned: pinned,
      preview: sub,
      needs: unread > 0,
      trailing: needsYou
          ? const QuietHand(size: 14)
          : unread > 0
              ? Container(
                  key: const ValueKey('group-unread'),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      color: AppColors.fg2, shape: BoxShape.circle),
                )
              : null,
    );
  }
}

/// Create a group: a title, the agents in it, and an optional lead.
Future<GroupSummary?> showCreateGroupSheet(
  BuildContext context, {
  required DaemonClient client,
  BuildContext? anchorContext,
}) =>
    kMobile
        ? showAppSheet<GroupSummary>(
            context,
            title: 'New group',
            maxWidth: 380,
            maxHeight: 720,
            child: _CreateGroupSheet(client: client),
          )
        : showSidePopover<GroupSummary>(context,
            anchorContext: anchorContext,
            title: 'New group',
            popoverKey: const ValueKey('create-group-popover'),
            width: 360,
            child: _CreateGroupSheet(client: client));

class _CreateGroupSheet extends StatefulWidget {
  const _CreateGroupSheet({required this.client});

  final DaemonClient client;

  @override
  State<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends State<_CreateGroupSheet> {
  final _title = TextEditingController();
  List<CoordinationAgent> _agents = const [];
  Map<String, InferenceProfile> _profiles = const {};
  final Set<String> _selected = {};
  String? _lead;
  bool _loading = true;
  bool _creating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    widget.client.getConfig().then((c) {
      if (mounted) {
        setState(() => _profiles = {for (final p in c.profiles) p.name: p});
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  /// Provider and model, never the raw profile id.
  String _metaLine(CoordinationAgent a) {
    final m = profileMeta(_profiles, a.deskProfile ?? a.profile);
    final prov = (m.provider ?? '').isEmpty ? '' : prettyProvider(m.provider!);
    final model =
        (_profiles[(a.deskProfile ?? a.profile ?? '').trim()]?.model ?? '')
            .trim();
    return [if (prov.isNotEmpty) prov, if (model.isNotEmpty) prettyModel(model)]
        .join(' \u00b7 ');
  }

  Future<void> _load() async {
    try {
      final all = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() {
        _agents = all.where((a) => !a.isLead && a.status != 'archived').toList()
          ..sort((a, b) => a.displayName.compareTo(b.displayName));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = thrownText(e);
        _loading = false;
      });
    }
  }

  String _name(CoordinationAgent a) => a.humanName;

  Future<void> _create() async {
    final title = _title.text.trim();
    if (title.isEmpty || _selected.isEmpty || _creating) return;
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final group = await widget.client.createGroup(
        title: title,
        members: _selected.toList(),
        lead: _lead,
      );
      if (mounted) Navigator.pop(context, group);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = thrownText(e);
        _creating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canCreate =
        _title.text.trim().isNotEmpty && _selected.isNotEmpty && !_creating;
    final n = _selected.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Several agents in one conversation. A lead answers first.',
            style: sans(13, height: 1.45, color: AppColors.fg3)),
        SizedBox(height: S.of(14)),
        FieldWell(
          minHeight: kMobile ? 48 : 38,
          alignment: Alignment.centerLeft,
          padding:
              EdgeInsets.symmetric(horizontal: S.of(14), vertical: S.of(10)),
          child: TextField(
            controller: _title,
            autofocus: true,
            cursorColor: AppColors.accent,
            onChanged: (_) => setState(() {}),
            style: sans(kMobile ? 15 : 13, color: AppColors.fg1),
            decoration: InputDecoration.collapsed(
              hintText: 'Group name',
              hintStyle: sans(kMobile ? 15 : 13, color: AppColors.fg3),
            ),
          ),
        ),
        SizedBox(height: S.s16),
        if (_loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s20),
            child: Center(child: Spinner(size: 20)),
          )
        else if (_error != null && _agents.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s12),
            child: Column(children: [
              ErrorText(_error!, style: TS.meta(AppColors.danger)),
              SizedBox(height: S.s8),
              Btn('Retry', small: true, onTap: _load),
            ]),
          )
        else if (_agents.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s12),
            child: Text('No agents available.', style: TS.meta()),
          )
        else ...[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: S.s2),
            child: Row(children: [
              Text('Agents', style: sans(13, color: AppColors.fg3)),
              const Spacer(),
              if (n > 0)
                Text('$n selected', style: sans(13, color: AppColors.fg3)),
            ]),
          ),
          SizedBox(height: S.s8),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(R.of(14)),
            ),
            child: Material(
              color: Colors.transparent,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < _agents.length; i++) ...[
                  if (i > 0) Container(height: 1, color: AppColors.line),
                  _AgentPickRow(
                    agent: _agents[i],
                    meta: _metaLine(_agents[i]),
                    name: _name(_agents[i]),
                    selected: _selected.contains(_agents[i].id),
                    showLead: n > 1 && _selected.contains(_agents[i].id),
                    lead: _lead == _agents[i].id,
                    onTap: () => setState(() {
                      final id = _agents[i].id;
                      if (!_selected.remove(id)) _selected.add(id);
                      if (_lead != null && !_selected.contains(_lead)) {
                        _lead = null;
                      }
                    }),
                    onLead: () => setState(() {
                      final id = _agents[i].id;
                      _lead = _lead == id ? null : id;
                    }),
                  ),
                ],
              ]),
            ),
          ),
        ],
        SizedBox(height: S.of(18)),
        if (_error != null && _agents.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: S.s8),
            child: ErrorText(_error!, style: TS.meta(AppColors.danger)),
          ),
        Btn(
            n == 0
                ? 'Create group'
                : 'Create group · $n ${n == 1 ? 'agent' : 'agents'}',
            busy: _creating,
            full: true,
            small: !kMobile,
            disabled: !canCreate && !_creating,
            onTap: _create),
      ],
    );
  }
}

class _AgentPickRow extends StatelessWidget {
  const _AgentPickRow({
    required this.agent,
    required this.meta,
    required this.name,
    required this.selected,
    required this.showLead,
    required this.lead,
    required this.onTap,
    required this.onLead,
  });

  final CoordinationAgent agent;
  final String meta;
  final String name;
  final bool selected;
  final bool showLead;
  final bool lead;
  final VoidCallback onTap;
  final VoidCallback onLead;

  @override
  Widget build(BuildContext context) {
    final profile = meta;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 56 : 44),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: S.s12, vertical: S.s8),
            child: Row(children: [
              kMobile
                  ? AgentMochi(agent.id, size: rowAvatarSize(56, max: 40))
                  : LitTile.agent(agent.id, size: rowAvatarSize(44, max: 28)),
              SizedBox(width: S.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(kMobile ? 15 : 13, color: AppColors.fg1)),
                    if (profile.isNotEmpty)
                      Text(profile,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(13, color: AppColors.fg3)),
                  ],
                ),
              ),
              if (showLead) ...[
                Semantics(
                  button: true,
                  selected: lead,
                  label: lead ? '$name is lead' : 'Make $name lead',
                  child: TapDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onLead,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: S.s6),
                      child: ExcludeSemantics(
                        child: Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: S.s8, vertical: S.of(3)),
                          decoration: BoxDecoration(
                            color: lead ? AppColors.accent : Colors.transparent,
                            borderRadius: BorderRadius.circular(R.card),
                            border: Border.all(
                                color: lead
                                    ? AppColors.accent
                                    : AppColors.lineStrong),
                          ),
                          child: Text(lead ? 'Lead' : 'Make lead',
                              style: sans(12,
                                  weight: lead ? W.strong : W.body,
                                  color: lead
                                      ? AppColors.accentFg
                                      : AppColors.fg3)),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: S.of(10)),
              ],
              AnimatedContainer(
                duration: Motion.quick,
                width: 22,
                height: 22,
                decoration: FillDecoration(
                  shape: BoxShape.circle,
                  color: selected ? AppColors.accent : Colors.transparent,
                  border: Border.all(
                      color: selected ? AppColors.accent : AppColors.lineStrong,
                      width: 1.5),
                ),
                child: selected
                    ? Center(
                        child: AppIcon('check',
                            size: 13, color: AppColors.accentFg))
                    : null,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _AgentPickChip extends StatelessWidget {
  const _AgentPickChip({
    required this.agent,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final CoordinationAgent agent;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.of(16)),
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: EdgeInsets.symmetric(horizontal: S.of(10), vertical: S.s6),
          decoration: FillDecoration(
            color: selected ? AppColors.accent : AppColors.surface2,
            borderRadius: BorderRadius.circular(R.of(16)),
            border:
                Border.all(color: selected ? AppColors.accent : AppColors.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AgentMochi(agent.id, size: 16),
            SizedBox(width: S.s6),
            Text(name,
                style: sans(12,
                    weight: W.label,
                    color: selected ? AppColors.accentFg : AppColors.fg1)),
          ]),
        ),
      );
}

/// The members sheet: who is in the group, the lead, and add/remove.
class GroupMembersSheet extends StatefulWidget {
  const GroupMembersSheet({
    super.key,
    required this.client,
    required this.group,
    this.onChanged,
    this.onDeleted,
  });

  final DaemonClient client;
  final GroupSummary group;

  /// Called with the group as the daemon last returned it.
  final ValueChanged<GroupSummary>? onChanged;
  final VoidCallback? onDeleted;

  @override
  State<GroupMembersSheet> createState() => _GroupMembersSheetState();
}

class _GroupMembersSheetState extends State<GroupMembersSheet> {
  late GroupSummary _group = widget.group;
  List<CoordinationAgent> _agents = const [];
  Map<String, CoordinationAgent> _byId = const {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadAgents();
  }

  Future<void> _loadAgents() async {
    try {
      final all = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() {
        _agents = all.where((a) => !a.isLead && a.status != 'archived').toList()
          ..sort((a, b) => a.displayName.compareTo(b.displayName));
        _byId = {for (final a in _agents) a.id: a};
      });
    } catch (_) {}
  }

  Future<void> _update(Future<GroupSummary> Function() call) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final g = await call();
      if (!mounted) return;
      setState(() => _group = g);
      widget.onChanged?.call(g);
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(String id, String kind) {
    if (kind == 'human') return 'You';
    return _byId[id]?.humanName ?? agentIdTitle(id);
  }

  List<CoordinationAgent> get _addable => [
        for (final a in _agents)
          if (!_group.agentIds.contains(a.id)) a,
      ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final m in _group.members)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s4),
            child: Row(children: [
              if (m.isAgent)
                kMobile
                    ? AgentMochi(m.id, size: 22)
                    : LitTile.agent(m.id, size: 22)
              else
                AppIcon('user', size: 18, color: AppColors.fg3),
              SizedBox(width: S.of(10)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_name(m.id, m.kind),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TS.body(AppColors.fg1)),
                    if (m.id == _group.lead)
                      Text('Lead', style: TS.caption(AppColors.accent)),
                  ],
                ),
              ),
              if (m.isAgent && m.id != _group.lead)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _update(() =>
                          widget.client.updateGroup(_group.id, lead: m.id)),
                  child: Text('Make lead', style: TS.label(AppColors.accent)),
                ),
              if (!m.isHuman)
                TextButton(
                  key: ValueKey('remove-${m.id}'),
                  onPressed: _busy
                      ? null
                      : () => _update(() => widget.client
                          .updateGroup(_group.id, removeMembers: [m.id])),
                  child: Text('Remove', style: TS.label(AppColors.danger)),
                ),
            ]),
          ),
        if (_addable.isNotEmpty) ...[
          SizedBox(height: S.of(10)),
          Text('Add agents', style: TS.label(AppColors.fg3)),
          SizedBox(height: S.s8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in _addable)
                _AgentPickChip(
                  agent: a,
                  name: a.humanName,
                  selected: false,
                  onTap: _busy
                      ? () {}
                      : () => _update(() => widget.client
                          .updateGroup(_group.id, addMembers: [a.id])),
                ),
            ],
          ),
        ],
        SizedBox(height: S.s16),
        Align(
          alignment: Alignment.centerLeft,
          child: TextAction('Delete group',
              icon: 'trash',
              danger: true,
              onTap: _busy
                  ? null
                  : () async {
                      if (await confirmDeleteGroup(
                          context, widget.client, _group)) {
                        widget.onDeleted?.call();
                      }
                    }),
        ),
      ],
    );
  }
}

/// A group conversation: agents and the local human, with `@` mentions.
/// Built on the same structure as AgentThreadScreen — a [Swr] feed
/// revalidated on coordination pushes, bubbles, pull to refresh — but the
/// roster, sender names and mentions are the group's own.
class GroupThreadScreen extends StatefulWidget {
  const GroupThreadScreen({
    super.key,
    required this.client,
    required this.group,
    this.onClose,
    this.registerGroupReload,
    this.embedded = false,
    this.showBack = true,
    this.focusEventId,
    @visibleForTesting this.voiceController,
    @visibleForTesting this.pickFiles,
  });

  final DaemonClient client;
  final GroupSummary group;
  final VoidCallback? onClose;
  final void Function(void Function())? registerGroupReload;

  /// Nested under a host that already draws `NavBackRow`.
  final bool embedded;
  final bool showBack;

  /// Scrolls to this message once it is loaded, e.g. from an Open thread.
  final String? focusEventId;

  @visibleForTesting
  final VoiceNoteController? voiceController;

  @visibleForTesting
  final Future<List<PickedLocalFile>> Function()? pickFiles;

  @override
  State<GroupThreadScreen> createState() => _GroupThreadScreenState();
}

class _GroupThreadScreenState extends State<GroupThreadScreen>
    with ReaderComposerFocus {
  @override
  String get deskKey => 'group:${widget.group.id}';
  @override
  FocusNode get deskFocus => _inputFocus;

  late final ReaderSearch _search = ReaderSearch(
    rows: () => [
      for (final item in _derivedThread().view.items)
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

  late GroupSummary _group = widget.group;
  late final Swr<List<CoordinationEvent>> _thread;
  final _input = MessageItemInput();
  final _inputFocus = FocusNode();
  final _scroll = AnchoredScrollController();
  final ChatBottomTracker _bottom = ChatBottomTracker();
  final Set<String> _shownIds = {};
  bool _rowsSeeded = false;
  List<CoordinationEvent> _events = const [];
  bool _loading = true;
  bool _sending = false;
  int _composerRevision = 0;
  String _composerText = '';
  int? _unreadDividerSequence;
  String? _error;

  /// Sent but not yet in a fetched list; merged back so a refetch can't hide.
  final List<CoordinationEvent> _pending = [];

  // Unsent here or by a live frame; hidden until a reload brings the redacted copy.
  final Set<String> _unsentIds = {};
  StreamSubscription<dynamic>? _unsentSub;
  // Sent here this session: their bubble gets the text-flight animation.
  final Set<String> _sendInIds = {};
  // Server event id -> the local id its bubble was first shown under.
  final Map<String, String> _flightAlias = {};
  final GlobalKey _inputFieldKey = GlobalKey();

  /// The post the next send quotes (`in_reply_to`), set from a bubble's Reply.
  CoordinationEvent? _replyTo;

  /// Why the message now back in the box did not go out.
  String _notSent = '';

  /// Posts that did not go, by their local id. Each keeps its bubble, dimmed,
  /// with Retry and Edit under it.
  final Map<String, _FailedPost> _failed = {};
  final Set<String> _retrying = {};

  /// Set when the answer is to these words of [_replyTo] rather than all of it.
  String _replyWords = '';
  final Map<String, GlobalKey> _messageKeys = {};
  // Last built rows, so a quote tap can jump to an unbuilt target.
  List<CoordinationEvent> _visibleRows = const [];
  int _rowOffset = 0;

  Map<String, CoordinationAgent> _agents = const {};

  /// The `@query` under the cursor, when the completion list should show.
  ({int start, String query})? _mention;

  late final ComposerAttachmentController _attachments =
      ComposerAttachmentController(
    client: widget.client,
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
    pickFilesOverride: widget.pickFiles,
  );

  late final VoiceNoteController _voice = widget.voiceController ??
      VoiceNoteController(
        client: widget.client,
        filePrefix: 'snippet-group-voice',
        onToast: (msg, {bool danger = false}) {
          if (mounted) toast(context, msg, danger: danger);
        },
        onConfirmTake: _attachVoiceBytes,
      );

  late final ThreadComposerKit _kit = ThreadComposerKit(
    input: _input,
    attachments: _attachments,
    voice: _voice,
    draftKey: Drafts.keyFor(widget.client.baseUrl, 'thread:${widget.group.id}'),
    onToast: (msg) {
      if (mounted) toast(context, msg);
    },
  );

  @override
  void initState() {
    super.initState();
    DraftSink.register(this, (t) {
      _input.text = t;
      _input.selection = TextSelection.collapsed(offset: t.length);
      _inputFocus.requestFocus();
    });
    _kit.start();
    _loadAgents();
    widget.registerGroupReload?.call(() => unawaited(_reloadGroup()));
    _thread = Swr<List<CoordinationEvent>>(
      client: widget.client,
      key: 'group-thread:${widget.group.id}',
      fetch: _fetchThread,
      revalidateOn: (e) =>
          Swr.coordinationForThread(e, widget.group.id) ||
          e['kind'] == 'session_decision',
      onChange: _sync,
    );
    final cached = _thread.data ?? const <CoordinationEvent>[];
    _unsentIds.addAll(cached.where(isUnsentEvent).map((e) => e.eventId));
    _events = withoutUnsent(cached, _unsentIds);
    _loading = _thread.data == null;
    _unsentSub = widget.client.deviceEvents.stream.listen((frame) {
      final unsent = MessageUnsentFrame.parse(frame);
      if (unsent != null && unsent.concerns(widget.group.id)) {
        _dropUnsent(unsent.eventId);
      }
    });
    if (_events.isNotEmpty) {
      _markUnreadBoundary();
      _jumpToBottom();
      _applyFocus();
    }
    _input.addListener(_onInputChanged);
    _inputFocus.addListener(_onInputChanged);
    _attachments.addListener(_touchComposer);
    _voice.addListener(_onComposerVoiceChanged);
  }

  @override
  void dispose() {
    DraftSink.unregister(this);
    if (!kMobile) _search.dispose();
    _unsentSub?.cancel();
    _thread.dispose();
    _kit.dispose();
    _attachments.removeListener(_touchComposer);
    _attachments.dispose();
    _voice.removeListener(_onComposerVoiceChanged);
    if (widget.voiceController == null) {
      _voice.dispose();
    }
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadAgents() async {
    try {
      final all = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() => _agents = {for (final a in all) a.id: a});
    } catch (_) {}
    try {
      final n = await openTaskCountFor(widget.client, _groupAgentIds);
      if (mounted) setState(() => _openTaskCount = n);
    } catch (_) {}
  }

  int? _openTaskCount;

  Set<String> get _groupAgentIds => {
        for (final m in _group.members)
          if (m.isAgent) m.id,
      };

  /// Member agent ids plus `everyone`, for mentions and highlighting.
  Set<String> get _mentionIds => {
        for (final m in _group.members)
          if (m.isAgent) m.id,
        'everyone',
      };

  void _touchComposer() => _composerRevision++;

  void _onComposerVoiceChanged() {
    if (_voice.isActive) _touchComposer();
  }

  void _onInputChanged() {
    if (_input.text != _composerText) {
      _composerText = _input.text;
      _touchComposer();
    }
    final sel = _input.selection;
    final next = sel.isValid && sel.isCollapsed
        ? mentionQueryAt(_input.text, sel.baseOffset)
        : null;
    if (next?.query != _mention?.query || next?.start != _mention?.start) {
      setState(() => _mention = next);
    }
  }

  List<({String id, String label, String? name})> get _mentionCandidates {
    final q = _mention?.query.toLowerCase() ?? '';
    final out = <({String id, String label, String? name})>[];
    void add(String id, String label, String? name) {
      if (q.isNotEmpty &&
          !id.toLowerCase().contains(q) &&
          !(name ?? '').toLowerCase().contains(q)) {
        return;
      }
      out.add((id: id, label: label, name: name));
    }

    for (final m in _group.members) {
      if (!m.isAgent) continue;
      add(m.id, _agents[m.id]?.humanName ?? agentIdTitle(m.id), m.id);
    }
    add('everyone', 'everyone', 'the whole group');
    return out.take(8).toList();
  }

  void _applyMention(String id) {
    final m = _mention;
    if (m == null) return;
    final text = _input.text;
    final cursor = _input.selection.baseOffset.clamp(0, text.length);
    final insert = '@$id ';
    final next = text.replaceRange(m.start, cursor, insert);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: m.start + insert.length),
    );
    setState(() => _mention = null);
    _inputFocus.requestFocus();
  }

  Future<void> _load({bool silent = false}) => _thread.refresh();

  /// On show: loading a group marks it read, so a hidden tab waits.
  bool _shown = true;
  bool _missed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = kMobile ||
        (TabShown.of(context) && TickerMode.valuesOf(context).enabled);
    if (!_shown || !_missed) return;
    _missed = false;
    scheduleMicrotask(() {
      if (mounted) _thread.refresh();
    });
  }

  Future<List<CoordinationEvent>> _fetchThread() async {
    final client = widget.client;
    final held = _thread.data;
    if (!_shown && held != null) {
      _missed = true;
      return held;
    }
    final events = await client.groupEventsAll(widget.group.id);
    // The daemon marked those read, and sends no event to say so.
    if (!kMobile) {
      unawaited(client.swr
          .entry<List<GroupSummary>>('groups')
          .revalidate(client.groups, force: true));
    }
    return events;
  }

  void _markUnreadBoundary() {
    if (_unreadDividerSequence != null || _events.isEmpty) return;
    final unread = widget.group.unread;
    if (unread <= 0) {
      _unreadDividerSequence = -1;
      return;
    }
    var left = unread;
    var at = _events.length - 1;
    for (; at >= 0; at--) {
      final e = _events[at];
      if (e.actorKind == 'human' || isReactionEvent(e)) continue;
      left--;
      if (left <= 0) break;
    }
    if (at < 0) at = 0;
    _unreadDividerSequence = _events[at].sequence;
  }

  void _sync() {
    if (!mounted) return;
    final next = _thread.data;
    if (next != null) {
      _unsentIds.addAll(next.where(isUnsentEvent).map((e) => e.eventId));
      final ids = {for (final e in next) e.eventId};
      final keys = {for (final e in next) e.idempotencyKey};
      _pending.removeWhere(
          (p) => ids.contains(p.eventId) || keys.contains(p.idempotencyKey));
    }
    final merged =
        next == null ? null : withoutUnsent([...next, ..._pending], _unsentIds);
    final hadNew = merged != null && merged.length > _events.length;
    final first = _events.isEmpty;
    final arrived = merged == null || first ? 0 : newFrom(_events, merged);
    setState(() {
      if (!_bottom.stickToBottom) _newBelow += arrived;
      if (merged != null) _events = merged;
      _markUnreadBoundary();
      _loading = _thread.loading;
      _error =
          next == null && _thread.error != null ? thrownText(_thread.error!) : null;
    });
    if (hadNew && !first && _bottom.stickToBottom) {
      _jumpToBottom(animated: true);
    }
    _applyFocus();
  }

  String? _focusPending;

  void _applyFocus() {
    final id = _focusPending ??= widget.focusEventId;
    if (id == null || id.isEmpty || !_events.any((e) => e.eventId == id)) {
      return;
    }
    _focusPending = '';
    // Two frames: the first layout of a new thread settles to the bottom.
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _scrollToMessage(id);
            }));
  }

  // The server's copy takes over the local bubble's row, so nothing re-enters.
  String _rowIdFor(CoordinationEvent e) =>
      _flightAlias[e.eventId] ??
      (_sendInIds.contains('local-${e.idempotencyKey}')
          ? 'local-${e.idempotencyKey}'
          : e.eventId.isNotEmpty
              ? e.eventId
              : 'seq-${e.sequence}');

  void _dropUnsent(String eventId) {
    if (!mounted) return;
    setState(() {
      _unsentIds.add(eventId);
      _events = withoutUnsent(_events, _unsentIds);
      _pending.removeWhere((e) => e.eventId == eventId);
      if (_replyTo?.eventId == eventId) _replyTo = null;
    });
  }

  void _unsend(CoordinationEvent e) => unawaited(confirmAndUnsend(context,
      client: widget.client, event: e, onGone: _dropUnsent));

  // The server only accepts a stored group post as `in_reply_to`.
  bool _canQuote(CoordinationEvent e) =>
      e.eventType == 'group_message' &&
      e.eventId.isNotEmpty &&
      !e.eventId.startsWith('local-');

  void _startReply(CoordinationEvent target,
      {WidgetBuilder? bubble, String words = ''}) {
    _touchComposer();
    _replyWords = words;
    if (!kMobile) {
      final anchor = DeskReplyAnchor.take();
      if (anchor != null) {
        final quote = words.isNotEmpty ? words : quotePreviewText(target.body, field: target.payload['attachments']);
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
    final agent = target.actorKind == 'human' ? null : target.actorId;
    final stamp = at == null ? null : _dayTimeStamp(at);
    unawaited(showPhoneReplyFocus(
      context,
      header: ReplyFocusHeader(
        name: agent == null
            ? (_group.title.trim().isEmpty ? 'Group' : _group.title.trim())
            : _agentName(agent),
        agentId: agent,
      ),
      time: stamp == null ? null : '${stamp.$1} ${stamp.$2}',
      mine: agent == null,
      bubbleBuilder: bubble,
      initialText: draft,
      hint: agent == null ? 'Reply' : 'Reply to ${_agentName(agent)}',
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

  String _quoteAuthor(CoordinationEvent e, {required String self}) =>
      e.actorKind == 'human' ? self : _agentName(e.actorId);

  GlobalKey _keyForEvent(String eventId) =>
      _messageKeys.putIfAbsent(eventId, GlobalKey.new);

  /// The message a link, reply or search last went to.
  (String, int)? _jumped;

  Object? _jumpTo(String id) => id.isEmpty
      ? null
      : _jumped?.$1 == id
          ? _jumped
          : _search.open && _search.current == id
              ? 'search'
              : null;

  void _scrollToMessage(String eventId) {
    setState(() => _jumped = (eventId, (_jumped?.$2 ?? 0) + 1));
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
    final rows = _visibleRows;
    if (!_scroll.hasClients || rows.isEmpty) return;
    if (!kMobile) {
      unawaited(revealRow(
        _scroll,
        count: () => _visibleRows.length,
        target: () => _visibleRows.indexWhere((e) => e.eventId == eventId),
        rowContext: (i) =>
            _messageKeys[_visibleRows[i].eventId]?.currentContext,
        current: () => mounted,
      ));
      return;
    }
    final idx = rows.indexWhere((e) => e.eventId == eventId);
    if (idx < 0) return;
    // Reversed list: the newest row sits at offset 0.
    final fromBottom = rows.length - 1 - idx + _rowOffset;
    final fraction = (fromBottom / (rows.length + _rowOffset)).clamp(0.0, 1.0);
    _scroll.jumpTo(_scroll.position.maxScrollExtent * fraction);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = _messageKeys[eventId]?.currentContext;
      if (after != null) Scrollable.ensureVisible(after, alignment: 0.3);
    });
  }

  bool _onScroll(ScrollNotification n) {
    // The floating jump button shows only while scrolled up.
    if (_bottom.handleScroll(n, _scroll) && mounted) {
      if (_bottom.stickToBottom) {
        _unreadBelow = false;
        _newBelow = 0;
      }
      setState(() {});
    }
    return false;
  }

  /// Unread messages wait below the reader: the jump button carries a dot.
  late bool _unreadBelow = _startsUnread;
  bool get _startsUnread => widget.group.unread > 0;
  late int _newBelow = widget.group.unread;

  void _rowResized(double delta, double? bottomInViewport) =>
      _bottom.rowResized(_scroll, delta, bottomInViewport);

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

  final _groupPostKeys = RequestKeys();

  String _groupPostKey(
    String slot, {
    required String body,
    List<String>? mentions,
    String? inReplyTo,
    String? reaction,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) {
    final signature = jsonEncode([
      widget.group.id,
      body,
      mentions,
      inReplyTo,
      reaction,
      remove,
      [for (final attachment in attachments) attachment.toSend()],
    ]);
    if (slot == 'composer') {
      if (Drafts.instance.attempt(_kit.draftKey, signature)
          case final before?) {
        _groupPostKeys.resume(slot, signature, before);
      }
    }
    return _groupPostKeys.take(slot, signature);
  }

  /// The draft may be sent again after a restart, under the same key.
  void _keepAttempt(String key) {
    if (_groupPostKeys.held('composer') case (final signature, final used)
        when used == key) {
      Drafts.instance.keepAttempt(_kit.draftKey, signature, used);
    }
  }

  Future<CoordinationEvent> _postGroup(
    String slot, {
    required String body,
    List<String>? mentions,
    String? inReplyTo,
    String? reaction,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    final groupId = widget.group.id;
    final key = _groupPostKey(
      slot,
      body: body,
      mentions: mentions,
      inReplyTo: inReplyTo,
      reaction: reaction,
      remove: remove,
      attachments: attachments,
    );
    // Even a gateway error may have arrived after the daemon committed.
    // Reuse this key until the exact send succeeds or the payload changes.
    final result = await widget.client.postGroup(
      groupId,
      body: body,
      mentions: mentions,
      inReplyTo: inReplyTo,
      reaction: reaction,
      remove: remove,
      attachments: attachments,
      idempotencyKey: key,
    );
    _groupPostKeys.settle(slot, key: key);
    if (slot == 'composer') Drafts.instance.settleAttempt(_kit.draftKey);
    return result;
  }

  Future<void> _send() async {
    if (_sending) return;
    if (!_attachments.checkSendable()) return;
    if (_voice.isRecording) {
      await _voice.stop();
    }
    if (_voice.hasTake && !await _voice.confirmTake(_attachVoiceBytes)) {
      return;
    }
    if (!_attachments.checkSendable()) return;
    if (!_attachments.checkSendLimit()) return;
    final typed = _input.text.trim();
    if (typed.isEmpty && _attachments.isEmpty) return;
    setState(() {
      _sending = true;
      _notSent = '';
    });
    final sentAttachments = _attachments.readyDrafts();
    final draftKey = _kit.draftKey;
    CoordinationEvent? replyTarget;
    var replyWords = '';
    String? key;
    String? localId;
    var failBody = '';
    List<String>? failMentions;
    var failFiles = const <MessageAttachment>[];
    try {
      replyWords = _replyTo == null ? '' : _replyWords;
      final body = [
        if (replyWords.isNotEmpty) quoteWords(replyWords),
        _attachments.bodyWith(typed),
      ].join('\n\n');
      if (!_attachments.checkMessage(body)) return;
      final files = _attachments.outgoing(body);
      final mentions = extractGroupMentions(_input.text, _mentionIds);
      failBody = body;
      failMentions = mentions.isEmpty ? null : mentions;
      failFiles = files;
      replyTarget = _replyTo;
      final replyId = replyTarget?.eventId;
      key = _groupPostKey(
        'composer',
        body: body,
        mentions: mentions.isEmpty ? null : mentions,
        inReplyTo: replyId,
        attachments: files,
      );
      localId = 'local-$key';
      final local = CoordinationEvent.fromJson({
        'event_id': localId,
        'thread_id': widget.group.id,
        'event_type': 'group_message',
        'actor_kind': 'human',
        'actor_id': 'human',
        'payload': {
          'body': body,
          if (files.isNotEmpty) 'meta': [for (final a in files) a.toSend()],
          if (files.any((a) => a.isVisibleFile))
            'attachments': [
              for (final a in files)
                if (a.isVisibleFile) a.toJson()
            ],
          if (replyId != null && replyId.isNotEmpty) ...{
            'reply_to': replyId,
            'in_reply_to': replyId,
          },
        },
        'idempotency_key': key,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      SendFlight.arm(_inputFieldKey);
      _input.clear();
      _attachments.clear();
      _pending.add(local);
      _sendInIds.add(localId);
      _rowsSeeded = true;
      _bottom.stickToBottom = true;
      setState(() {
        _replyTo = null;
        _mention = null;
        _events = [..._events, local];
      });
      _jumpToBottom(animated: true);
      await _voice.discard();
      final ev = await _postGroup(
        'composer',
        body: body,
        mentions: mentions.isEmpty ? null : mentions,
        inReplyTo: replyId,
        attachments: files,
      );
      if (ev.eventId.isNotEmpty) _flightAlias[ev.eventId] = localId;
      if (!mounted) return;
      _pending.removeWhere((p) => p.eventId == localId);
      // A live refetch may already have brought the server's copy.
      final echoed = _events.any((p) => p.eventId == ev.eventId);
      if (!echoed) _pending.add(ev);
      setState(() => _events = [
            for (final p in _events)
              if (p.eventId != localId) p else if (!echoed) ev
          ]);
      _thread.refresh();
    } catch (e) {
      // The live echo proves delivery even if the response was lost.
      if (_events.any((p) => p.eventId != localId && p.idempotencyKey == key)) {
        _groupPostKeys.settle('composer', key: key);
        return;
      }
      if (mounted && key != null && localId != null) {
        // The post stays where it was, marked not sent, so nothing typed is
        // lost; Retry sends it again under the same key, Edit takes it back.
        setState(() => _failed[localId!] = _FailedPost(
              key: key!,
              body: failBody,
              mentions: failMentions,
              inReplyTo: replyTarget?.eventId,
              files: failFiles,
              draft: Draft(text: typed, attachments: sentAttachments),
              replyTarget: replyTarget,
              replyWords: replyWords,
            ));
      } else if (!mounted && !kMobile && key != null) {
        _keepAttempt(key);
        Drafts.instance.putBack(
            draftKey, Draft(text: typed, attachments: sentAttachments));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _retryFailed(String localId) async {
    final m = _failed[localId];
    if (m == null || _retrying.contains(localId)) return;
    setState(() => _retrying.add(localId));
    try {
      final ev = await widget.client.postGroup(
        widget.group.id,
        body: m.body,
        mentions: m.mentions,
        inReplyTo: m.inReplyTo,
        attachments: m.files,
        idempotencyKey: m.key,
      );
      _groupPostKeys.settle('composer', key: m.key);
      Drafts.instance.settleAttempt(_kit.draftKey);
      if (ev.eventId.isNotEmpty) _flightAlias[ev.eventId] = localId;
      if (!mounted) return;
      _pending.removeWhere((p) => p.eventId == localId);
      final echoed = _events.any((p) => p.eventId == ev.eventId);
      if (!echoed) _pending.add(ev);
      setState(() {
        _failed.remove(localId);
        _events = [
          for (final p in _events)
            if (p.eventId != localId) p else if (!echoed) ev
        ];
      });
      _thread.refresh();
    } catch (_) {
      // Still not sent; the line stays for another try.
    } finally {
      if (mounted) setState(() => _retrying.remove(localId));
    }
  }

  /// Takes the post back into the composer to change it.
  void _editFailed(String localId) {
    final m = _failed.remove(localId);
    if (m == null) return;
    _pending.removeWhere((p) => p.eventId == localId);
    setState(() {
      _events = [
        for (final p in _events)
          if (p.eventId != localId) p
      ];
      if (_replyTo == null && m.replyTarget != null) {
        _replyTo = m.replyTarget;
        _replyWords = m.replyWords;
      }
    });
    if (kMobile) {
      if (_input.text.isEmpty) {
        _input.value = TextEditingValue(
          text: m.draft.text,
          selection: TextSelection.collapsed(offset: m.draft.text.length),
        );
      }
      if (_attachments.isEmpty) _attachments.restore(m.draft.attachments);
    } else {
      _keepAttempt(m.key);
      _kit.putBack(m.draft);
    }
    _inputFocus.requestFocus();
  }

  /// A post that did not go sits a step back from the ones that did.
  Widget _dimIf(bool dim, Widget child) =>
      dim ? Opacity(opacity: 0.65, child: child) : child;

  Widget _notSentLine(CoordinationEvent e) => NotSentLine(
        busy: _retrying.contains(e.eventId),
        onRetry: () => unawaited(_retryFailed(e.eventId)),
        onEdit: () => _editFailed(e.eventId),
      );

  Future<void> _reloadGroup() async {
    final List<GroupSummary> all;
    try {
      all = await widget.client.groupsIncludingArchived();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final g = all.where((g) => g.id == _group.id).firstOrNull;
    if (g == null) {
      _closePage();
      return;
    }
    setState(() => _group = g);
  }

  String get _title =>
      _group.title.trim().isEmpty ? 'Group' : _group.title.trim();

  String _agentName(String id) => groupMemberName(
      GroupMember.fromJson({'kind': 'agent', 'id': id}), _agents);

  /// The agent's own name, shown on post headers; the mascot is the face.
  String _agentFullName(String id) => _agentName(id);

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
    if (!kMobile) return _deskBuild();
    final hideChrome = widget.embedded;
    return _kit.dropTarget(Material(
      color: AppColors.pageCanvas,
      child: _chrome(
          SafeArea(
            top: !hideChrome,
            bottom: false,
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(child: _body(hideChrome: hideChrome)),
                      if (!hideChrome)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: _header(),
                        ),
                      Positioned(
                        right: 12,
                        bottom: 8,
                        child: JumpToLatest(
                          visible: !_bottom.stickToBottom,
                          unread: _unreadBelow,
                          onTap: _jumpToLatest,
                        ),
                      ),
                    ],
                  ),
                ),
                _composer(),
              ],
            ),
          ),
          hideChrome),
    ));
  }

  Widget _deskBuild() => _kit.dropTarget(Material(
        color: AppColors.surface1,
        child: ReaderBox.wrap(Column(children: [
          _deskHeader(),
          Expanded(
            child: Stack(clipBehavior: Clip.hardEdge, children: [
              Positioned.fill(child: _body(hideChrome: true)),
              Positioned(
                left: 0,
                right: 0,
                bottom: 12,
                child: Center(
                  heightFactor: 1,
                  child: JumpToLatest(
                    visible: !_bottom.stickToBottom,
                    unread: _unreadBelow,
                    count: _newBelow,
                    onTap: _jumpToLatest,
                  ),
                ),
              ),
            ]),
          ),
          _composer(),
        ])),
      ));

  Widget _deskHeader() {
    if (_search.open) {
      return ReaderHeader(child: ReaderSearchBar(search: _search));
    }
    final docked =
        widget.embedded || ShellRequestScope.maybeOf(context) != null;
    return ListenableBuilder(
      listenable: widget.client.presence,
      builder: (_, __) {
        final waiting = _waitingAgent;
        return ReaderHeader(
          title: _title,
          detail: groupActivityStatus(_group, _agentName) ?? _memberNames(),
          status: waiting == null
              ? null
              : ReaderNeedsYou(since: sinceOf(waiting.since)),
          actions: [
            ReaderIconButton('search',
                key: const ValueKey('reader-search'),
                tooltip: 'Search this chat',
                onTap: _search.show),
            if (docked)
              const ReaderPanelButton()
            else ...[
              ReaderIconButton('task',
                  tooltip: (_openTaskCount ?? 0) > 0
                      ? 'Tasks, $_openTaskCount open'
                      : 'Tasks',
                  onTap: () => openTasksPage(context, widget.client,
                      agentIds: _groupAgentIds)),
              ReaderIconButton('info',
                  tooltip: 'Group info', onTap: _openGroupInfo),
              if (widget.onClose != null)
                ReaderIconButton('x', tooltip: 'Close', onTap: _closePage),
            ],
          ],
        );
      },
    );
  }

  void _openGroupInfo() => unawaited(showGroupInfo(
        context,
        client: widget.client,
        group: _group,
        onOpenTasks: () =>
            openTasksPage(context, widget.client, agentIds: _groupAgentIds),
        onChanged: () => unawaited(_reloadGroup()),
      ));

  Widget _header() {
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    return ListenableBuilder(
      listenable: widget.client.presence,
      builder: (_, __) => StageBar(
        members: _stageMembers(),
        title: _title,
        subtitle: _stageSubtitle(),
        subtitleHand: _groupNeedsYou,
        onTap: _openGroupInfo,
        onBack: widget.onClose != null || canPop ? _closePage : null,
      ),
    );
  }

  /// The explicit turn holder stands first on the stage.
  List<String> _activeIds() {
    final turn = _group.turnAgent;
    return turn == null || turn.isEmpty ? const [] : [turn];
  }

  List<StageMember> _stageMembers() {
    final active = _activeIds();
    final ids = [
      ...{...active.where(_group.agentIds.contains)},
    ];
    final ordered = [
      ...ids,
      for (final id in _group.agentIds)
        if (!ids.contains(id)) id,
    ];
    return [
      for (final id in ordered)
        StageMember(id,
            state: active.contains(id)
                ? AgentCharacterState.working
                : AgentCharacterState.idle),
    ];
  }

  /// Who holds the turn, else the member count.
  String _stageSubtitle() {
    final status = groupActivityStatus(_group, _agentName);
    if (status != null) return status;
    // Members by name: "X Scout, Buddy and you".
    return _memberNames(you: _group.members.any((m) => m.kind == 'human'));
  }

  String _memberNames({bool you = false}) {
    final names = [
      for (final id in _group.agentIds) _agentName(id),
      if (you) 'you',
    ];
    if (names.length <= 1) return names.join();
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  /// Any agent in the group is waiting on you.
  bool get _groupNeedsYou => _waitingAgent != null;

  /// The agent that has waited on you the longest.
  Presence? get _waitingAgent {
    Presence? first;
    for (final id in _group.agentIds) {
      final p = widget.client.presence.presenceForAgentId(id);
      if (p == null ||
          p.state != 'waiting' ||
          (p.detail != 'user' && p.detail.isNotEmpty)) {
        continue;
      }
      if (first == null || p.since < first.since) first = p;
    }
    return first;
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static DateTime? _eventTime(CoordinationEvent e) =>
      DateTime.tryParse(e.createdAt)?.toLocal();

  static (String, String) _dayTimeStamp(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(t.year, t.month, t.day))
        .inDays;
    final day = !kMobile
        ? chatDayLabel(t)
        : switch (days) {
            0 => 'Today',
            1 => 'Yesterday',
            > 1 && < 7 => _weekdays[t.weekday - 1],
            _ => t.year == now.year
                ? '${t.day} ${_months[t.month - 1]}'
                : '${t.day} ${_months[t.month - 1]} ${t.year}',
          };
    return (day, wallClock(t));
  }

  ({
    List<CoordinationEvent> source,
    ThreadView view,
    Map<CoordinationEvent, Widget> cards
  })? _threadDerived;

  ({
    List<CoordinationEvent> source,
    ThreadView view,
    Map<CoordinationEvent, Widget> cards
  }) _derivedThread() {
    final cached = _threadDerived;
    if (cached != null && identical(cached.source, _events)) return cached;
    final view = classifyThread(
      _events,
      ThreadCtx(
        surface: ThreadSurface.group,
        desktop: !kMobile,
        agentName: _agentName,
      ),
    );
    final cards = <CoordinationEvent, Widget>{};
    for (final item in view.items) {
      if (item is! ThreadCard) continue;
      final card = agentThreadEventCard(
        item.event,
        client: widget.client,
        agentId: item.event.actorId,
        events: _events,
      );
      // An approval that went through leaves no row on desktop.
      if (card is DecidedCard && card.settledAway) {
        cards[item.event] = const SizedBox.shrink(key: ValueKey('settled'));
        continue;
      }
      if (card != null) cards[item.event] = card;
    }
    // Desktop: artifacts one agent sent one after another, in separate
    // messages, show as one stack on the first one's row, as in a chat with
    // one agent; the rest leave no row.
    for (final stack in view.stacks.values) {
      final parts = [
        for (final e in stack)
          if (artifactStackPart(e, e.actorId) case final p?) p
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
    return _threadDerived = (source: _events, view: view, cards: cards);
  }

  Widget _body({required bool hideChrome}) {
    final topPad = !kMobile
        ? kReaderGap
        : hideChrome
            ? 12.0
            : StageBar.height;
    if (_loading) {
      return Padding(
          padding: EdgeInsets.only(top: topPad), child: const ChatSkeleton());
    }
    if (_error != null) {
      return Center(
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
      );
    }
    final d = _derivedThread();
    final items = d.view.items;
    final cards = d.cards;
    final reactionsByTarget = d.view.reactions;
    if (items.isEmpty) {
      final ids = _group.agentIds;
      final names = [for (final id in ids) _agentName(id)];
      final who = names.length <= 1
          ? names.join()
          : '${names.take(names.length - 1).join(', ')} and ${names.last}';
      final lead = _group.lead;
      return LayoutBuilder(
        builder: (_, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: c.maxHeight,
            child: ChatEmptyIntro(
              ids: ids,
              name: _title,
              purpose: [
                if (who.isNotEmpty) '$who.',
                if (lead != null && lead.isNotEmpty)
                  '${_agentName(lead)} leads.',
              ].join(' '),
              note: 'Everyone in the group sees what you send',
              onRefresh: () => unawaited(_load(silent: true)),
              stale: _thread.error != null,
              suggestions: kMobile
                  ? const [
                      'Who is working on what?',
                      'Give me a status round',
                      'What is blocked?',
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
    if (!_rowsSeeded) {
      _rowsSeeded = true;
      for (final item in items) {
        _shownIds.add(_rowIdFor(item.event));
      }
    }
    const offset = 0;
    _visibleRows = [for (final item in items) item.event];
    _rowOffset = offset;
    final byId = d.view.byId;
    final rowIndex = <Key, int>{
      for (var i = 0; i < items.length; i++)
        ValueKey(_rowIdFor(items[i].event)): items.length - 1 - i + offset,
    };
    final quiet = chatQuietMarks(items);
    // Reversed so the thread opens at its newest post with no jump.
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: OpenCards(
        chat: widget.group.id,
        onMoving: (now) => _bottom.cardMoving(now, _scroll),
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: kMobile
              ? EdgeInsets.fromLTRB(S.s16, topPad, S.s16, S.s16)
              // With the composer's own 8, the last line ends 22 above it.
              : EdgeInsets.fromLTRB(24, topPad, 24, 14),
          itemCount: items.length + offset,
          findChildIndexCallback: (key) => rowIndex[key],
          itemBuilder: (_, raw) {
            final index = raw;
            final i = items.length - 1 - index;
            final rowItem = items[i];
            final e = rowItem.event;
            if (cards[e]?.key == const ValueKey('settled')) {
              return const SizedBox.shrink();
            }
            if (quiet.hidden.contains(i)) {
              return KeyedSubtree(
                  key: ValueKey(_rowIdFor(e)), child: const SizedBox.shrink());
            }
            final rowId = _rowIdFor(e);
            final fresh = _rowsSeeded && _shownIds.add(rowId);
            final at = _eventTime(e);
            final prevAt = i > 0 ? _eventTime(items[i - 1].event) : null;
            final showStamp =
                at != null && (prevAt == null || !_sameDay(prevAt, at));
            final stamp = showStamp ? _dayTimeStamp(at) : null;
            final unreadHere = kMobile &&
                _unreadDividerSequence != null &&
                _unreadDividerSequence! > 0 &&
                e.sequence == _unreadDividerSequence;
            final item = _wideCap(CardJump(
              jump: _jumpTo(e.eventId),
              child: _item(
                rowItem,
                card: cards[e],
                index: i,
                stamp: stamp,
                reactions: reactionsByTarget[e.eventId] ?? const [],
                byId: byId,
                prevId: i > 0 ? items[i - 1].event.eventId : null,
                marks: quiet.marks[i],
              ),
            ));
            return KeyedSubtree(
              key: ValueKey(rowId),
              child: RowSizeWatch(
                onResize: _rowResized,
                child: MessageEnter(
                  animate: fresh &&
                      _bottom.stickToBottom &&
                      !(kMobile && _sendInIds.contains(rowId)),
                  child: unreadHere
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: UnreadDivider(count: widget.group.unread),
                            ),
                            item,
                          ],
                        )
                      : item,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _sendReaction(CoordinationEvent target, String reaction) async {
    if (target.eventId.isEmpty) return;
    final shown = messageReactionEmoji(reaction);
    final remove = (groupMessageReactions(_events)[target.eventId] ?? const [])
        .any((r) => r.mine && r.name == shown);
    final key = 'local-react-${DateTime.now().microsecondsSinceEpoch}';
    final local = CoordinationEvent.fromJson({
      'event_id': key,
      'thread_id': widget.group.id,
      'event_type': 'group_message',
      'actor_kind': 'human',
      'actor_id': 'human',
      'payload': {
        'body': '',
        'kind': 'reaction',
        'reply_to': target.eventId,
        'in_reply_to': target.eventId,
        'reaction': reaction,
        if (remove) 'removed': true,
      },
      'idempotency_key': key,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _pending.add(local);
    setState(() => _events = [..._events, local]);
    try {
      final ev = await _postGroup(
        'reaction:${target.eventId}:$reaction',
        body: '',
        inReplyTo: target.eventId,
        reaction: reaction,
        remove: remove,
      );
      if (!mounted) return;
      _pending.removeWhere((p) => p.eventId == key);
      _pending.add(ev);
      _thread.refresh();
    } catch (e) {
      _pending.removeWhere((p) => p.eventId == key);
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
    final local = CoordinationEvent.fromJson({
      'event_id': key,
      'thread_id': widget.group.id,
      'event_type': 'group_message',
      'actor_kind': 'human',
      'actor_id': 'human',
      'payload': {
        'body': choice,
        'reply_to': target.eventId,
        'in_reply_to': target.eventId,
      },
      'idempotency_key': key,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _pending.add(local);
    setState(() => _events = [..._events, local]);
    _jumpToBottom(animated: true);
    try {
      final ev = await _postGroup(
        'choice:${target.eventId}',
        body: choice,
        inReplyTo: target.eventId,
      );
      if (!mounted) return;
      _pending.removeWhere((p) => p.eventId == key);
      _pending.add(ev);
      _thread.refresh();
    } catch (e) {
      _pending.removeWhere((p) => p.eventId == key);
      if (!mounted) return;
      setState(() => _events = [
            for (final ev in _events)
              if (ev.eventId != key) ev
          ]);
      toast(context, thrownText(e), danger: true);
    }
  }

  /// Reactions ride the bubble's bottom corner as one small pill.
  Widget _withTapback(
          Widget bubble, CoordinationEvent e, List<ReactionGroup> reactions,
          {required bool mine}) =>
      reactions.isEmpty
          ? bubble
          : ReactionTuck(
              reactions: reactions,
              mine: mine,
              onReact: (name) => unawaited(_sendReaction(e, name)),
              child: bubble,
            );

  Widget _item(
    ThreadItem rowItem, {
    Widget? card,
    required int index,
    required (String, String)? stamp,
    List<ReactionGroup> reactions = const [],
    Map<String, CoordinationEvent> byId = const {},
    String? prevId,
    List<ToolStep>? marks,
  }) {
    final e = rowItem.event;
    final run = (first: rowItem.first, last: rowItem.last);
    final sys = rowItem is ThreadSystemLine ? rowItem.text : null;
    // Phone rhythm: a hairline inside a run, 28 run to run.
    final topGap = index == 0
        ? 0.0
        : kMobile
            ? (run.first ? ChatColors.groupGap : ChatColors.runGap)
            : (run.first || stamp != null ? kBubbleTurnGap : kBubbleRunGap);
    if (sys != null) {
      final at = _eventTime(e);
      final time = at == null ? null : _dayTimeStamp(at).$2;
      final kind = groupNoticeKind(e);
      final toId = e.payload['to_agent_id']?.toString() ?? '';
      return Padding(
        padding: EdgeInsets.only(top: topGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (stamp != null) _dayDivider(stamp),
            GroupNotice(
              text: sys,
              handoffBrief: groupHandoffBrief(e),
              kind: kind,
              time: kind == GroupNoticeKind.plain ? null : time,
              fromAgent: kind == GroupNoticeKind.turn
                  ? (e.payload['from_agent_id']?.toString() ?? e.actorId)
                  : null,
              toAgent: kind == GroupNoticeKind.turn ? toId : null,
            ),
          ],
        ),
      );
    }
    final mine = e.actorKind == 'human';
    final choices = eventChoices(e);
    final chosen = choices.isEmpty ? null : chosenReplyFor(e, _events);
    // Variant C: both sides bubble on the phone — the agent's turn sits left
    // on s2, yours right on s3.
    final msg = rowItem is ThreadMessage ? rowItem : null;
    final bodyText = msg?.text ??
        stripHarnessEnvelopes(
            e.payload['body'] is String ? e.payload['body'] as String : '');
    final replyToId = groupReplyTo(e);
    final quotedTarget = replyToId == null ? null : byId[replyToId];
    // Desktop: a reply right under the message it answers needs no quote.
    final adjacent = !kMobile && replyToId != null && replyToId == prevId;
    if (!kMobile) {
      return _deskItem(
        e,
        card: card,
        mine: mine,
        stamp: stamp,
        topGap: topGap,
        first: run.first || stamp != null,
        reactions: reactions,
        choices: choices,
        chosen: chosen,
        forwarded: msg?.forwarded,
        body: bodyText,
        marks: marks,
        quote: replyToId == null || adjacent || e.body.startsWith('> ')
            ? null
            : _deskQuote(replyToId, quotedTarget),
      );
    }
    // An agent's reply that opens a run reads quote first, then who
    // wrote it, then the bubble: its line rises from the 18 point face.
    final quoteFirst = replyToId != null && !mine && run.first;
    final quote = replyToId == null
        ? null
        : ReplyContextLine(
            spineX: quoteFirst ? 9 : 6,
            indent: quoteFirst ? 24 : null,
            reach: quoteFirst ? 5 : 9,
            text: quotedTarget != null
                ? quotePreviewText(quotedTarget.body,
                    field: quotedTarget.payload['attachments'])
                : 'Original message unavailable',
            author: quotedTarget == null
                ? null
                : _quoteAuthor(quotedTarget, self: 'You'),
            mine: mine,
            deleted: _unsentIds.contains(replyToId),
            onTap: quotedTarget != null
                ? () => _scrollToMessage(quotedTarget.eventId)
                : null,
          );
    final quotedLine = quote == null
        ? null
        : Padding(
            padding: EdgeInsets.only(
              top: S.s2,
              bottom: S.s2,
              left: mine ? 0 : GroupPostHeader.indent,
              right: mine ? S.s4 : 0,
            ),
            child: quote,
          );
    Widget buildContent({bool withQuote = true}) =>
        card ??
        ChatMessageWithAttachments(
          meta: e.payload['meta'],
          eventId: e.eventId,
          client: widget.client,
          body: msg?.text ??
              stripHarnessEnvelopes(e.payload['body'] is String
                  ? e.payload['body'] as String
                  : ''),
          draft: !mine && e.payload['is_draft'] == true,
          forwarded: msg?.forwarded,
          attachments: e.payload['attachments'],
          mine: mine,
          quote: withQuote && !quoteFirst ? quote : null,
          markdown: (text) => groupBubbleMarkdown(text, _mentionIds),
          wrapText: (child) {
            return mine
                ? _yourBubble(child, first: run.first, tail: run.last)
                : ChatBubble(
                    mine: false,
                    first: run.first,
                    tail: run.last,
                    // A forward's quote needs the run width, not the reply's.
                    hug: msg?.forwarded == null ? chatHugText(bodyText) : null,
                    child: child);
          },
          softLineBreak: true,
        );
    final notSent = mine && _failed.containsKey(e.eventId);
    final receiptSending =
        mine && !notSent && e.eventId.startsWith('local-');
    return Padding(
      key: e.eventId.isEmpty ? null : _keyForEvent(e.eventId),
      padding: EdgeInsets.only(top: topGap),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (stamp != null) _dayDivider(stamp),
          if (quoteFirst)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: quote,
            ),
          if (!mine && run.first)
            Padding(
              padding: EdgeInsets.only(top: S.s2),
              child: GroupPostHeader(
                agentId: e.actorId,
                name: _agentFullName(e.actorId),
                mascot: _agentName(e.actorId),
              ),
            ),
          if (quotedLine != null && !quoteFirst && card != null) quotedLine,
          _sendFlight(
              e.eventId,
              MessageBubbleInteractive(
                text: e.body,
                mine: mine,
                onReply: _canQuote(e) && !_group.isArchived
                    ? () => _startReply(e,
                        bubble: (_) => buildContent(withQuote: false))
                    : null,
                onReact: (name) => unawaited(_sendReaction(e, name)),
                // The daemon allows unsend in archived groups too.
                onUnsend: canUnsend(e) ? () => _unsend(e) : null,
                onTrack: mine && e.eventId.isNotEmpty
                    ? () => unawaited(trackMessage(context,
                        client: widget.client, event: e, nameOf: _agentName))
                    : null,
                onInfo: () => showGroupMessageInfo(
                  context,
                  client: widget.client,
                  event: e,
                  agentName: _agentName,
                ),
                // The lifted copy draws exactly what sits in the lift slot.
                focusBuilder: (_) =>
                    _withTapback(buildContent(), e, reactions, mine: mine),
                builder: (_, __, bubbleKey) => _rowFor(
                  card: card,
                  mine: mine,
                  trailingText: bubbleWidthText(e.body,
                      attachments: e.payload['attachments'],
                      meta: e.payload['meta']),
                  trailing: marks == null || mine
                      ? null
                      : PhoneRunTag(
                          key: ValueKey('marks-${e.eventId}'),
                          steps: marks,
                          client: widget.client),
                  child: _dimIf(
                      notSent,
                      MessageLiftSlot(
                        key: bubbleKey,
                        child: _withTapback(buildContent(), e, reactions,
                            mine: mine),
                      )),
                ),
              )),
          // Variant C drops read ticks; only an in-flight send shows.
          if (mine && receiptSending)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: ReceiptTicks(delivered: false, sending: true),
            ),
          if (notSent)
            Align(alignment: Alignment.centerRight, child: _notSentLine(e)),
          // Seen: who read it, as faces under the run's last bubble.
          if (mine && run.last) _seenByLine(e, lift: reactions.isEmpty),
          if (choices.isNotEmpty)
            LayoutBuilder(
              builder: (_, box) {
                final max = box.maxWidth.isFinite ? box.maxWidth : 520.0;
                return Padding(
                  padding: EdgeInsets.only(
                    top: S.s6,
                    left: mine ? 0 : GroupPostHeader.indent,
                    right: mine ? S.of(5) : 0,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: max),
                    child: ChatChoices(
                      choices: choices,
                      chosen: chosen,
                      onPick: (choice) => unawaited(_sendChoice(e, choice)),
                    ),
                  ),
                );
              },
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
            : _quoteAuthor(target, self: 'You'),
        onTap: target == null ? null : () => _scrollToMessage(id),
      );

  Widget _deskItem(
    CoordinationEvent e, {
    required Widget? card,
    required bool mine,
    required (String, String)? stamp,
    required double topGap,
    required bool first,
    required List<ReactionGroup> reactions,
    required List<String> choices,
    required String? chosen,
    required ForwardedQuote? forwarded,
    required String body,
    required Widget? quote,
    List<ToolStep>? marks,
  }) {
    final content = card ??
        ChatMessageWithAttachments(
          meta: e.payload['meta'],
          eventId: e.eventId,
          client: widget.client,
          body: body,
          draft: !mine && e.payload['is_draft'] == true,
          forwarded: forwarded,
          attachments: e.payload['attachments'],
          mine: mine,
          markdown: (text) => groupMarkdownWithMentions(text, _mentionIds),
        );
    return Padding(
      key: e.eventId.isEmpty ? null : _keyForEvent(e.eventId),
      padding: EdgeInsets.only(top: topGap),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stamp != null) _dayDivider(stamp),
          MessageBubbleInteractive(
            text: e.body,
            mine: mine,
            at: _eventTime(e),
            onReply: _canQuote(e) && !_group.isArchived
                ? () => _startReply(e)
                : null,
            onQuote: _canQuote(e) && !_group.isArchived
                ? (words) => _startReply(e, words: words)
                : null,
            onReact: (name) => unawaited(_sendReaction(e, name)),
            // The daemon allows unsend in archived groups too.
            onUnsend: canUnsend(e) ? () => _unsend(e) : null,
            onTrack: mine && e.eventId.isNotEmpty
                ? () => unawaited(trackMessage(context,
                    client: widget.client, event: e, nameOf: _agentName))
                : null,
            onInfo: () => showGroupMessageInfo(context,
                client: widget.client, event: e, agentName: _agentName),
            builder: (_, __, bubbleKey) => ReaderBubble(
                key: bubbleKey,
                mine: mine,
                boxed: card == null,
                wide: card is ArtifactStack,
                faceId: mine ? null : e.actorId,
                firstOfRun: first,
                time: _eventTime(e) == null ? null : wallClock(_eventTime(e)!),
                decorate: (bubble) =>
                    _withTapback(bubble, e, reactions, mine: mine),
                name: mine ? 'You' : _agentFullName(e.actorId),
                sending: mine &&
                    !_failed.containsKey(e.eventId) &&
                    e.eventId.startsWith('local-'),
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
                        chosen: chosen,
                        onPick: (c) => unawaited(_sendChoice(e, c)),
                      ),
                child: _dimIf(mine && _failed.containsKey(e.eventId), content)),
          ),
          if (mine && _failed.containsKey(e.eventId))
            Align(alignment: Alignment.centerRight, child: _notSentLine(e)),
        ],
      ),
    );
  }

  /// Seen: the faces of the agents whose receipt says seen (or replied),
  /// tucked under the run's last bubble; nothing until someone has read it.
  Widget _seenByLine(CoordinationEvent e, {bool lift = true}) {
    final receipts = e.receipts;
    if (receipts == null) return const SizedBox.shrink();
    final ids = <String>{
      for (final r in receipts.agents)
        if (r.seenAt != null ||
            r.bestState == 'seen' ||
            r.bestState == 'replied')
          r.agentId,
    }.toList();
    if (ids.isEmpty) return const SizedBox.shrink();
    if (!kMobile) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, right: 4),
        child: Align(
          alignment: Alignment.centerRight,
          child: SeenFaces(
            key: const ValueKey('seen-faces'),
            agentIds: ids,
            names: [for (final id in ids) _agentName(id)],
            size: 14,
          ),
        ),
      );
    }
    return Transform.translate(
      offset: Offset(-6, lift ? -7 : 2),
      child: Align(
        alignment: Alignment.centerRight,
        child: SeenFaces(
          key: const ValueKey('seen-faces'),
          agentIds: ids,
          names: [for (final id in ids) _agentName(id)],
        ),
      ),
    );
  }

  /// Your post on the phone, variant C: s3, radius 16, a squared tail corner
  /// on the run's last bubble, at most 80 percent of the width.
  Widget _yourBubble(Widget body, {bool first = true, bool tail = true}) =>
      ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: (MediaQuery.sizeOf(context).width - 32) * 0.8),
        child: ChatBubble(mine: true, first: first, tail: tail, child: body),
      );

  /// Phone: the day alone, one 12pt line, 16 above and below.
  Widget _dayDivider((String, String) stamp) => kMobile
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
              child: Text(stamp.$1,
                  style: sans(12, color: AppColors.fg3, tabular: true))))
      : ChatDayDivider(stamp.$1);

  // Cards share the bubbles' lane: same avatar column, same width cap.
  Widget _rowFor({
    required Widget? card,
    required bool mine,
    required Widget child,
    Widget? trailing,
    String? trailingText,
  }) =>
      !mine
          ? Padding(
              padding: EdgeInsets.only(left: GroupPostHeader.indent),
              // Variant C: the agent's bubble lane, capped like the DM's.
              child: ChatBubbleRow(
                  mine: false,
                  fill: card != null,
                  trailing: trailing,
                  trailingText: trailingText,
                  child: child))
          : ChatBubbleRow(mine: true, fill: card != null, child: child);

  Widget _wideCap(Widget child) => kMobile ? child : ChatMeasure(child: child);

  Widget _sendFlight(String id, Widget child) =>
      kMobile && _sendInIds.contains(id)
          ? SendFlightTarget(child: child)
          : child;

  Future<void> _attachVoiceBytes(Uint8List bytes, String name) =>
      _attachments.attachRecordedTake(bytes, name, _voice.uploadTake);

  bool _canSend() =>
      (_input.text.trim().isNotEmpty ||
          _attachments.isNotEmpty ||
          _voice.isActive) &&
      !_sending &&
      !_attachments.isUploading;

  // Enter picks the first match while the mention list is open.
  void _enter() {
    final c = _mention != null ? _mentionCandidates : const [];
    if (c.isNotEmpty) {
      _applyMention(c.first.id);
    } else if (!kMobile && (_canSend() || _attachments.isUploading)) {
      unawaited(_send());
    }
  }

  Future<void> _rejoinGroup() async {
    try {
      final updated = await widget.client
          .updateGroup(_group.id, addMembers: const ['human']);
      if (!mounted) return;
      setState(() => _group = updated);
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  Widget _archivedComposer() => Container(
        padding: EdgeInsets.fromLTRB(S.s16, S.of(10), S.s16,
            S.of(10) + MediaQuery.paddingOf(context).bottom),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          border: Border(
              top: BorderSide(
                  color: AppColors.border, width: AppColors.hairline)),
        ),
        child: Row(children: [
          Expanded(
            child: Text('This group is archived. Rejoin it to post again.',
                style: sans(13, color: AppColors.fg2)),
          ),
          SizedBox(width: S.s12),
          Btn('Rejoin', small: true, onTap: () => unawaited(_rejoinGroup())),
        ]),
      );

  Widget _composer() {
    if (_group.isArchived) return _archivedComposer();
    return ValueListenableBuilder<bool>(
        valueListenable: _kit.dragging,
        builder: (context, dragging, _) => ChatComposer(
              input: _input,
              focus: _inputFocus,
              fieldKey: _inputFieldKey,
              hint: kMobile
                  ? 'Reply to $_title'
                  : 'Message $_title, @ to address one',
              highlight: dragging,
              quietCapsule: true,
              shortcuts: _kit.shortcuts(
                  canSend: _canSend,
                  onSend: () => unawaited(_send()),
                  extra: {
                    const SingleActivator(LogicalKeyboardKey.enter): _enter,
                    if (!kMobile && _replyTo != null)
                      const SingleActivator(LogicalKeyboardKey.escape): () =>
                          setState(() => _replyTo = null),
                  }),
              contentInsertion: _kit.keyboardContent,
              voice: _voice,
              listen: _attachments,
              banner: _replyTo == null
                  ? null
                  : PendingReplyBanner(
                      author: _quoteAuthor(_replyTo!, self: 'yourself'),
                      text: _replyWords.isNotEmpty
                          ? _replyWords
                          : quotePreviewText(_replyTo!.body,
                              field: _replyTo!.payload['attachments']),
                      onClear: () => setState(() => _replyTo = null),
                    ),
              above: [
          LiveLinkStrip(
              live: widget.client.deviceEvents.live,
              onRetry: widget.client.deviceEvents.retryNow),
                if (_mention != null && _mentionCandidates.isNotEmpty)
                  _mentionList(),
              ],
              attachments: () => _attachments.isNotEmpty
                  ? _attachments.buildBar(context,
                      input: _input, onInsertText: _kit.putBackText)
                  : null,
              onAttach: () => unawaited(_attachments.pickFromSheet(context)),
        onAttachPhotos: () =>
            unawaited(_attachments.pickFiles(imagesOnly: true)),
              onAttachFrom: (a) =>
                  unawaited(_attachments.pickFromSheet(context, anchor: a)),
              onRecordMore: () =>
                  unawaited(_voice.recordMore(_attachVoiceBytes)),
              sending: _sending,
              fileCount: _attachments.fileCount,
              uploading: _attachments.isUploading,
              fileProblem: () => _attachments.problem,
              notSent: _notSent,
              lastSent: () => _events.reversed
                  .where((e) => e.actorKind == 'human' && !isReactionEvent(e))
                  .map((e) => hideAttachmentMarkers(e.body).trim())
                  .firstWhere((text) => text.isNotEmpty, orElse: () => ''),
              hasDraft: () =>
                  _input.text.trim().isNotEmpty || _attachments.isNotEmpty,
              canSend: _canSend,
              onSend: () => unawaited(_send()),
            ));
  }

  Widget _mentionList() {
    final candidates = _mentionCandidates;
    return Container(
      margin: EdgeInsets.only(bottom: S.s6),
      decoration: BoxDecoration(
        color: kMobile ? AppColors.surface2 : AppColors.surface1,
        borderRadius: BorderRadius.circular(kMobile ? 10 : R.of(8)),
        border: kMobile
            ? null
            : Border.all(color: AppColors.paneLine, width: AppColors.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in candidates)
            InkWell(
              onTap: () => _applyMention(c.id),
              child: Container(
                height: kMobile ? 48 : 32,
                padding: EdgeInsets.symmetric(
                    horizontal: S.s12, vertical: kMobile ? 0 : 0),
                child: Row(children: [
                  if (kMobile)
                    Container(width: 2, height: 36, color: Colors.transparent)
                  else
                    const SizedBox.shrink(),
                  if (kMobile) const SizedBox(width: 8),
                  if (c.id == 'everyone')
                    AppIcon('users',
                        size: kMobile ? 20 : 16, color: AppColors.fg3)
                  else if (kMobile)
                    AgentMochi(c.id, size: 28)
                  else
                    LitTile.agent(c.id, size: 18),
                  SizedBox(width: kMobile ? 10 : S.s8),
                  Expanded(
                    child: Text(c.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: kMobile
                            ? sans(14,
                                weight: FontWeight.w500, color: AppColors.fg1)
                            : sans(12.5,
                                color: Color.lerp(
                                    AppColors.fg1, AppColors.fg2, 0.3))),
                  ),
                  if (c.name != null && c.name != c.label)
                    Text('@${c.id}', style: sans(12, color: AppColors.fg3)),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}


/// What a group post that did not go needs to be sent again or edited.
class _FailedPost {
  _FailedPost({
    required this.key,
    required this.body,
    required this.mentions,
    required this.inReplyTo,
    required this.files,
    required this.draft,
    required this.replyTarget,
    required this.replyWords,
  });
  final String key;
  final String body;
  final List<String>? mentions;
  final String? inReplyTo;
  final List<MessageAttachment> files;
  final Draft draft;
  final CoordinationEvent? replyTarget;
  final String replyWords;
}

import 'dart:async';
import 'desk/desk_press.dart';
import 'app_popover.dart' show DeskGlass;
import 'desk/desk_rail.dart' show deskFocusRing;
import 'desk/desk_tip.dart';
import 'desk/reader/reader_bubble.dart' show ReaderQuote;
import 'desk/reader/reader_header.dart' show ReaderIconButton;
import 'keyboard_moves.dart';
import 'motion_routes.dart' show BackSwipeYield;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'snippet_icons.dart';

import 'chat/attachment_model.dart';
import 'chat/desk_reply_box.dart' show DeskReplyAnchor;
import 'chat/chat_style.dart' show ChatBubbleFill, fullMoment;
import 'chat/message_focus_overlay.dart';
import 'chat/message_items.dart' show visibleMessageWords;
import 'chat/message_moves.dart';
import 'desk_tokens.dart';
import 'emoji_text.dart';
import 'media_views.dart';
import 'mochi.dart';
import 'mobile_kit/tokens.dart' show kAndroidLook;
import 'models.dart';
import 'platform.dart';
import 'tap_detector.dart' show HitArea, TapDetector;
import 'theme.dart';
import 'widgets.dart';

/// Quick reactions offered on a message; any single emoji is accepted.
const kMessageReactions = <String>['👍', '❤️', '😂', '👀', '✅'];

/// The "+" sheet: signals for working with agents, grouped by what they do,
/// with what each means. Five to a row on the phone sheet.
const kMoreReactionGroups = <(String, List<(String, String)>)>[
  (
    'Steer',
    [
      ('🚀', 'Ship it'),
      ('🫡', 'On it'),
      ('⏳', 'Waiting'),
      ('🛑', 'Stop'),
      ('⚠️', 'Careful'),
    ]
  ),
  (
    'Review',
    [
      ('🔍', 'Look closer'),
      ('🐛', 'Bug'),
      ('🧪', 'Test it'),
      ('🧹', 'Clean up'),
      ('📌', 'Remember'),
    ]
  ),
  (
    'Respond',
    [
      ('🤝', 'Agreed'),
      ('🎯', 'Spot on'),
      ('💡', 'Idea'),
      ('🧠', 'Smart'),
      ('🙏', 'Thanks'),
      ('💯', 'Fully'),
      ('🔥', 'Great'),
      ('🤯', 'Wow'),
      ('👏', 'Nice work'),
      ('✨', 'Polished'),
    ]
  ),
];

final kMoreReactions = <(String, String)>[
  for (final (_, items) in kMoreReactionGroups) ...items,
];

/// Agents react with names; show them as emoji so both merge into one chip.
String messageReactionEmoji(String name) => switch (name) {
      'check' => '✅',
      'eyes' => '👀',
      'thumbs_up' => '👍',
      'question' => '❓',
      'thinking' => '🤔',
      _ => name,
    };

class ReactionGroup {
  const ReactionGroup({
    required this.name,
    required this.count,
    required this.mine,
    this.actors = const [],
  });

  final String name;
  final int count;
  final bool mine;

  /// `kind:id` of everyone who reacted, first first.
  final List<String> actors;
}

String reactionActorLabel(String actor) {
  final i = actor.indexOf(':');
  if (i < 0) return actor;
  if (actor.substring(0, i) == 'human') return 'You';
  return actor.substring(i + 1);
}

/// How many messages from others [now] has past the end of [before].
int newFrom(List<CoordinationEvent> before, List<CoordinationEvent> now) {
  final newest = before.fold(0, (a, e) => math.max(a, e.sequence));
  return now
      .where((e) =>
          e.sequence > newest &&
          e.actorKind != 'human' &&
          !isReactionEvent(e) &&
          e.body.trim().isNotEmpty)
      .length;
}

bool isReactionEvent(CoordinationEvent e) =>
    e.reaction != null || e.payload['kind'] == 'reaction';

/// Group reactions by target `eventId`, preserving first-seen reaction order
/// and deduplicating repeated identical reactions from the same actor.
Map<String, List<ReactionGroup>> groupMessageReactions(
  List<CoordinationEvent> events,
) {
  final raw = <String, Map<String, Set<String>>>{};
  for (final e in events) {
    final reaction = e.reaction;
    final target = e.replyTo;
    if (reaction == null || target == null) continue;
    final name = messageReactionEmoji(reaction);
    final byName = raw.putIfAbsent(target, () => <String, Set<String>>{});
    final actors = byName.putIfAbsent(name, () => <String>{});
    final actor = '${e.actorKind}:${e.actorId.isEmpty ? e.eventId : e.actorId}';
    if (e.payload['removed'] == true) {
      actors.removeWhere((a) =>
          a == actor || (e.actorKind == 'human' && a.startsWith('human:')));
    } else {
      actors.add(actor);
    }
  }
  final out = <String, List<ReactionGroup>>{};
  raw.forEach((target, byName) {
    final groups = [
      for (final entry in byName.entries)
        if (entry.value.isNotEmpty)
          ReactionGroup(
            name: entry.key,
            count: entry.value.length,
            mine: entry.value.any((a) => a.startsWith('human:')),
            actors: entry.value.toList(),
          ),
    ];
    if (groups.isNotEmpty) out[target] = groups;
  });
  return out;
}

/// [field] is the event's `attachments` field, used when no text is left.
String quotePreviewText(String raw, {Object? field}) {
  final (_, body) = splitPastedBlocks(raw);
  final clean = visibleMessageWords(hideAttachmentMarkers(body)).trim();
  if (clean.isNotEmpty) {
    return clean.replaceAll(RegExp(r'\s+'), ' ');
  }
  final items = messageAttachments(field, raw);
  if (items.isNotEmpty) return items.first.label;
  return visibleMessageWords(raw).trim();
}

/// Quoted reply line shown above a bubble (2 lines max, muted, 2 px left border
/// in `AppColors.fg3`).
class QuotedReplyLine extends StatelessWidget {
  const QuotedReplyLine({
    super.key,
    required this.text,
    this.mine = false,
    this.onTap,
    this.author,
    this.deleted = false,
  });

  final String text;
  final bool mine;
  final VoidCallback? onTap;

  /// Who wrote the original, shown over its excerpt when known.
  final String? author;

  /// The original is gone; shows "Original message deleted".
  final bool deleted;

  // MSG-06: s2 card radius 8, 2pt fg3 bar, 34 high, one line.
  Widget _desk(double maxW) => Container(
        constraints: BoxConstraints(maxWidth: maxW),
        height: 34,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 2, color: AppColors.fg3),
          const SizedBox(width: 10),
          if (deleted) ...[
            Icon(SnippetIcons.x, size: 12, color: AppColors.fg3),
            const SizedBox(width: 6),
            Flexible(
              child: Text('Original message deleted',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, color: AppColors.fg3)),
            ),
          ] else ...[
            if (author != null) ...[
              Text('Replying to $author:',
                  maxLines: 1,
                  style:
                      sans(12, weight: FontWeight.w500, color: AppColors.fg2)),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, color: AppColors.fg3)),
            ),
          ],
          const SizedBox(width: 10),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final maxW = mine ? (kMobile ? 280.0 : 440.0) : 460.0;
    final row = !kMobile
        ? _desk(maxW)
        : Container(
            constraints: BoxConstraints(maxWidth: maxW),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              // Inside a bubble the quote steps back toward the page surface;
              // outside one it keeps the raised quiet surface treatment.
              color: ChatBubbleFill.of(context) == null
                  ? AppColors.surface2
                  : AppColors.surface1,
              borderRadius: BorderRadius.circular(11),
            ),
            child: IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                        width: 3,
                        color: deleted ? AppColors.fgDisabled : AppColors.fg2),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(9, 7, 10, 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (author != null || deleted)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  deleted
                                      ? 'Original message deleted'
                                      : author!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sans(12.5,
                                      height: 16 / 12.5,
                                      weight: FontWeight.w500,
                                      color: AppColors.fg2),
                                ),
                              ),
                            if (!deleted)
                              Text(
                                text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: sans(13.5,
                                    height: 18 / 13.5, color: AppColors.fg1),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ]),
            ),
          );
    if (onTap == null || (deleted && !kMobile)) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: HitArea(child: row),
      ),
    );
  }
}

/// Composer banner showing the pending `_replyTo` target with a clear button.
class PendingReplyBanner extends StatelessWidget {
  const PendingReplyBanner({
    super.key,
    required this.author,
    required this.text,
    required this.onClear,
  });

  final String author;
  final String text;
  final VoidCallback onClear;

  // Outside the input, with its text on the input's own 12 inset.
  Widget _desk() => Padding(
        padding: const EdgeInsets.only(left: 12, bottom: 6),
        child: Row(children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ReaderQuote(
                  author: author == 'yourself' ? 'You' : author, text: text),
            ),
          ),
          const SizedBox(width: 8),
          ReaderIconButton('x',
              size: 28, iconSize: 14, tooltip: 'Clear reply', onTap: onClear),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return _desk();
    final target = kAndroidLook ? 48.0 : 44.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          // One tonal step above the quiet s2 capsule so the pending context
          // reads as its own strip without adding another outline.
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(16),
        ),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 3, color: AppColors.fg2),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Replying to $author',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12.5,
                            height: 16 / 12.5,
                            weight: W.label,
                            color: AppColors.fg2)),
                    const SizedBox(height: 2),
                    Text(text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13.5,
                            height: 18 / 13.5, color: AppColors.fg1)),
                  ],
                ),
              ),
            ),
            Center(
              child: Semantics(
                button: true,
                label: 'Clear reply',
                excludeSemantics: true,
                child: IconName(
                  'Clear reply',
                  child: TapDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onClear,
                    child: SizedBox.square(
                      dimension: target,
                      child: Center(
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                              color: AppColors.surface2,
                              shape: BoxShape.circle),
                          child: Center(
                              child:
                                  AppIcon('x', size: 14, color: AppColors.fg2)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Grouped reaction chips rendered beneath a target message bubble.
class MessageReactionChips extends StatelessWidget {
  const MessageReactionChips({
    super.key,
    required this.reactions,
    required this.mine,
    required this.onReact,
  });

  final List<ReactionGroup> reactions;
  final bool mine;
  final ValueChanged<String> onReact;

  /// How far the tapback rises above and past the bubble's corner.
  static const double rise = 12;
  static const double overhang = 6;

  @override
  Widget build(BuildContext context) {
    if (reactions.isEmpty) return const SizedBox.shrink();
    if (!kMobile) {
      return DeskReactionRow(
        reactions: reactions,
        onReact: onReact,
        alignment: mine ? WrapAlignment.end : WrapAlignment.start,
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final r in reactions)
          _ReactionChip(
            group: r,
            onTap: () => onReact(r.name),
            onLongPress: () => showReactionPeople(context, reactions),
          ),
      ],
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.group,
    required this.onTap,
    required this.onLongPress,
  });

  final ReactionGroup group;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final agent = group.actors
        .where((a) => !a.startsWith('human:'))
        .map((a) => a.split(':').last)
        .cast<String?>()
        .firstWhere((_) => true, orElse: () => null);
    return Semantics(
      label: '${messageReactionEmoji(group.name)} ${group.count}',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(kMobile ? 16 : R.of(6)),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          height: 32,
          constraints: const BoxConstraints(minWidth: 46),
          padding: EdgeInsets.only(left: agent == null ? 10 : 4, right: 10),
          decoration: BoxDecoration(
            color: AppColors.surface3,
            borderRadius: BorderRadius.circular(kMobile ? 16 : R.of(6)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (agent != null) ...[
              AgentMochi(agent, size: 24),
              const SizedBox(width: 4),
            ],
            Text(messageReactionEmoji(group.name), style: emojiTextStyle(16)),
            if (group.count > 1) ...[
              const SizedBox(width: 4),
              Text('${group.count}',
                  style: sans(12,
                      weight: FontWeight.w500,
                      color: AppColors.fg2,
                      tabular: true)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Compact row offering `Reply` and the quick emoji reactions.
/// What a hold on a message picked in [showMessageActionsSheet].
sealed class MessageAction {}

class ReplyAction extends MessageAction {}

class ReactAction extends MessageAction {
  ReactAction(this.emoji);
  final String emoji;
}

/// The view a held message opens: a preview, Reply and Copy, then every
/// reaction with what it means.
Future<void> showMessageActionsSheet(
  BuildContext context, {
  required String text,
  VoidCallback? onReply,
  ValueChanged<String>? onReact,
}) async {
  final picked = await showAppSheet<MessageAction>(
    context,
    title: 'Message',
    maxWidth: 400,
    maxHeight: 640,
    child: MessageActionsView(
      text: text,
      showReply: onReply != null,
      showReactions: onReact != null,
    ),
  );
  switch (picked) {
    case ReplyAction():
      onReply?.call();
    case ReactAction(:final emoji):
      onReact?.call(emoji);
    case null:
  }
}

/// Selected text inside a message, reported up by [MessageSelectionArea] so the
/// right-click menu can offer "Copy selection".
class _MessageMenuScope extends InheritedWidget {
  const _MessageMenuScope({required this.selection, required super.child});
  final ValueNotifier<String> selection;

  @override
  bool updateShouldNotify(_MessageMenuScope old) => old.selection != selection;
}

/// Desktop text selection for a message body, with the app's message menu in
/// place of the system Copy / Select All one.
class MessageSelectionArea extends StatelessWidget {
  const MessageSelectionArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final holder = context
        .dependOnInheritedWidgetOfExactType<_MessageMenuScope>()
        ?.selection;
    return SelectionArea(
      onSelectionChanged: holder == null
          ? null
          : (content) => holder.value = content?.plainText ?? '',
      contextMenuBuilder: (_, __) => const SizedBox.shrink(),
      child: child,
    );
  }
}

bool _messageMenuOpen = false;

/// Desktop message menu: quick reactions, when it was written, then actions.
Future<void> showMessageContextMenu(
  BuildContext context, {
  required Offset point,
  required String text,
  String selection = '',
  VoidCallback? onReply,
  ValueChanged<String>? onReact,
  VoidCallback? onInfo,
  VoidCallback? onUnsend,
  VoidCallback? onTrack,
  DateTime? at,
  ValueChanged<String>? onQuote,
}) async {
  // One menu at a time: a second right-click while open must not stack another.
  if (_messageMenuOpen) return;
  _messageMenuOpen = true;
  final String? picked;
  try {
    picked = await _showSplitMenu(context,
        point: point,
        react: onReact != null,
        time: at == null ? '' : fullMoment(at),
        actions: [
          if (onReply != null) ('reply', 'reply', 'Reply'),
          if (onQuote != null && selection.trim().isNotEmpty)
            ('quote', 'message', 'Reply to selection'),
          if (text.trim().isNotEmpty) ('copy', 'copy', 'Copy'),
          if (onInfo != null) ('info', 'info', 'Message info'),
          if (onTrack != null) ('track', 'list-checks', 'Track'),
          if (onUnsend != null) ('unsend', 'trash', 'Unsend'),
        ]);
  } finally {
    _messageMenuOpen = false;
  }
  if (picked == null) return;
  if (picked == 'reply') {
    onReply?.call();
  } else if (picked == 'quote') {
    onQuote?.call(selection.trim());
  } else if (picked == 'info') {
    onInfo?.call();
  } else if (picked == 'unsend') {
    onUnsend?.call();
  } else if (picked == 'track') {
    onTrack?.call();
  } else if (picked == 'copy') {
    await Clipboard.setData(ClipboardData(text: visibleMessageWords(text)));
    if (context.mounted) toast(context, 'Copied');
  } else if (picked == 'more') {
    if (!context.mounted) return;
    final more = await _showSplitMenu(context, point: point, grid: true);
    if (more != null && more.startsWith('react:')) {
      onReact?.call(more.substring(6));
    }
  } else if (picked.startsWith('react:')) {
    onReact?.call(picked.substring(6));
  }
}

/// Desktop: a reaction pill floating above a separate card of actions.
Future<String?> _showSplitMenu(
  BuildContext context, {
  Offset? point,
  BuildContext? anchor,
  bool react = true,
  bool grid = false,
  String time = '',
  List<(String, String, String)> actions = const [],
}) =>
    showAppMenu<String>(context,
        point: point,
        anchor: anchor,
        below: anchor != null,
        color: Colors.transparent,
        shape: const RoundedRectangleBorder(),
        items: [
          _SplitMenuEntry(
              react: react, grid: grid, time: time, actions: actions)
        ]);

class _SplitMenuEntry extends PopupMenuEntry<String> {
  const _SplitMenuEntry(
      {required this.react,
      required this.grid,
      required this.time,
      required this.actions});
  final bool react;
  final bool grid;
  final String time;
  final List<(String, String, String)> actions;

  @override
  double get height {
    if (grid) return 148;
    final reaction = react ? 36.0 : 0.0;
    final gap = react && actions.isNotEmpty ? 6.0 : 0.0;
    final card = actions.isEmpty
        ? 0.0
        : 8.0 + (actions.length + (time.isEmpty ? 0 : 1)) * 28.0;
    return reaction + gap + card;
  }

  @override
  bool represents(String? value) => false;

  @override
  State<_SplitMenuEntry> createState() => _SplitMenuEntryState();
}

class _SplitMenuEntryState extends State<_SplitMenuEntry> {
  final _first = FocusNode();

  @override
  void initState() {
    super.initState();
    // Arrow keys work at once when the menu key opened this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.grid) _first.requestFocus();
    });
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  void _pick(String v) => Navigator.of(context).pop(v);


  Widget _tile(String label, String value, Widget child) => DeskPress(
        label: label,
        onTap: () => _pick(value),
        builder: (_, state) => Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: state.lit ? AppColors.surface3 : null,
              borderRadius: BorderRadius.circular(6)),
          foregroundDecoration: deskFocusRing(state.focus, 6),
          child: child,
        ),
      );

  Widget _emoji(String emoji, {String? tip}) {
    final b = _tile('React ${tip ?? emoji}', 'react:$emoji',
        Text(emoji, style: emojiTextStyle(15)));
    return tip == null
        ? b
        : Tooltip(message: tip, excludeFromSemantics: true, child: b);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.grid) {
      return DeskGlass(
        radius: 10,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Wrap(children: [
            for (final (e, label) in kMoreReactions) _emoji(e, tip: label),
          ]),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.react)
          DeskGlass(
            radius: 10,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final e in kMessageReactions) _emoji(e),
                _tile('More reactions', 'more',
                    AppIcon('plus', size: 14, color: AppColors.fg3)),
              ]),
            ),
          ),
        if (widget.react && widget.actions.isNotEmpty)
          const SizedBox(height: 6),
        if (widget.actions.isNotEmpty)
          // As wide as its rows need, like every desktop menu.
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
            child: IntrinsicWidth(child: DeskGlass(
            radius: 10,
            child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (widget.time.isNotEmpty)
                Container(
                  height: 28,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(widget.time,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: Desk.time)),
                ),
              for (final (i, (value, icon, label)) in widget.actions.indexed)
                DeskPress(
                  focusNode: i == 0 ? _first : null,
                  onTap: () => _pick(value),
                  builder: (_, state) => Container(
                    height: 28,
                    decoration: BoxDecoration(
                        color: state.lit ? AppColors.surface3 : null,
                        borderRadius: BorderRadius.circular(6)),
                    foregroundDecoration: deskFocusRing(state.focus, 6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(children: [
                        AppIcon(icon,
                            size: 14,
                            color: value == 'unsend'
                                ? AppColors.danger
                                : AppColors.fg3),
                        const SizedBox(width: 8),
                        Text(label,
                            style: sans(12,
                                color: value == 'unsend'
                                    ? AppColors.danger
                                    : AppColors.fg1)),
                      ]),
                    ),
                  ),
                ),
            ]),
          )))),
      ],
    );
  }
}

/// The reaction pill on its own, under the control that opened it.
Future<void> showReactionPicker(BuildContext anchor,
    {required ValueChanged<String> onReact}) async {
  var picked = await _showSplitMenu(anchor, anchor: anchor);
  if (picked == 'more' && anchor.mounted) {
    picked = await _showSplitMenu(anchor, anchor: anchor, grid: true);
  }
  if (picked != null && picked.startsWith('react:')) {
    onReact(picked.substring(6));
  }
}

class MessageActionsView extends StatelessWidget {
  const MessageActionsView({
    super.key,
    required this.text,
    this.showReply = true,
    this.showReactions = true,
  });
  final String text;
  final bool showReply;
  final bool showReactions;

  @override
  Widget build(BuildContext context) {
    void pick(MessageAction a) => Navigator.of(context).pop(a);
    final preview = quotePreviewText(text);
    final hasCopy = text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(S.s16, 0, S.s16, S.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (preview.isNotEmpty)
            Container(
              padding:
                  EdgeInsets.symmetric(horizontal: S.s12, vertical: S.of(10)),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(R.lg),
              ),
              child: Text(
                preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(13, color: AppColors.fg2),
              ),
            ),
          if (showReply || hasCopy) ...[
            SizedBox(height: S.s12),
            Row(
              children: [
                if (showReply)
                  Expanded(
                    child: _SheetAction(
                      icon: 'reply',
                      label: 'Reply',
                      onTap: () => pick(ReplyAction()),
                    ),
                  ),
                if (showReply && hasCopy) SizedBox(width: S.s8),
                if (hasCopy)
                  Expanded(
                    child: _SheetAction(
                      icon: 'copy',
                      label: 'Copy',
                      onTap: () {
                        Clipboard.setData(
                            ClipboardData(text: visibleMessageWords(text)));
                        toast(context, 'Copied');
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
              ],
            ),
          ],
          if (showReactions) ...[
            SizedBox(height: S.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final emoji in kMessageReactions)
                  Semantics(
                    button: true,
                    label: 'React $emoji',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(R.lg),
                      onTap: () => pick(ReactAction(emoji)),
                      child: SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: Text(emoji, style: emojiTextStyle(26)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: S.s12),
            Text('More',
                style: sans(12, weight: W.label, color: AppColors.fg3)),
            SizedBox(height: S.s8),
            LayoutBuilder(builder: (context, c) {
              final cols = (c.maxWidth / 76).floor().clamp(3, 6);
              final w = c.maxWidth / cols;
              return Wrap(
                children: [
                  for (final (emoji, meaning) in kMoreReactions)
                    Semantics(
                      button: true,
                      label: 'React $emoji, $meaning',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(R.card),
                        onTap: () => pick(ReactAction(emoji)),
                        child: SizedBox(
                          width: w,
                          height: 64,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(emoji, style: emojiTextStyle(24)),
                              SizedBox(height: S.s4),
                              Text(
                                meaning,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(11, color: AppColors.fg3),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction(
      {required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface2,
      borderRadius: BorderRadius.circular(R.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(icon, size: 15, color: AppColors.fg2),
              SizedBox(width: S.s6),
              Text(label,
                  style: sans(13, weight: W.label, color: AppColors.fg2)),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiftScope extends InheritedWidget {
  const _LiftScope({required this.lifted, required super.child});

  final bool lifted;

  @override
  bool updateShouldNotify(_LiftScope old) => old.lifted != lifted;
}

/// Holds the part of a message that the phone menu lifts: give it the
/// builder's bubble key. While the lifted copy shows, this part paints
/// nothing, so the message never shows twice.
class MessageLiftSlot extends StatelessWidget {
  const MessageLiftSlot({required GlobalKey super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lifted =
        context.dependOnInheritedWidgetOfExactType<_LiftScope>()?.lifted ??
            false;
    return Opacity(opacity: lifted ? 0 : 1, child: child);
  }
}

/// Holding a message opens the focused overlay (phone) or context menu
/// (desktop); on phone, swiping right replies.
class MessageBubbleInteractive extends StatefulWidget {
  const MessageBubbleInteractive({
    super.key,
    required this.text,
    this.mine = false,
    this.onReply,
    this.onReact,
    this.onInfo,
    this.onUnsend,
    this.onTrack,
    this.at,
    this.onQuote,
    this.focusBuilder,
    required this.builder,
  });

  final String text;
  final bool mine;
  final VoidCallback? onReply;
  final ValueChanged<String>? onReact;
  final VoidCallback? onInfo;

  /// Offered only while the message may still be unsent.
  final VoidCallback? onUnsend;

  /// Offered on the user's own messages that an agent may owe a reply to.
  final VoidCallback? onTrack;

  /// When it was written, first in the desktop menu.
  final DateTime? at;

  /// Desktop: answers just the selected words.
  final ValueChanged<String>? onQuote;
  final WidgetBuilder? focusBuilder;
  final Widget Function(
          BuildContext context, VoidCallback openActions, GlobalKey bubbleKey)
      builder;

  @override
  State<MessageBubbleInteractive> createState() =>
      _MessageBubbleInteractiveState();
}

class _MessageBubbleInteractiveState extends State<MessageBubbleInteractive>
    with SingleTickerProviderStateMixin {
  static const double _swipeTrigger = 56.0;
  static const double _swipeMax = 72.0;

  final GlobalKey _bubbleKey = GlobalKey();
  final GlobalKey _contentKey = GlobalKey();
  bool _lifted = false;
  final ValueNotifier<String> _selection = ValueNotifier('');
  late final AnimationController _spring;

  double _dragOffset = 0;
  double _springStart = 0;
  double? _downGlobalX;
  bool _crossedThreshold = false;

  @override
  void initState() {
    super.initState();
    _selection.addListener(() {
      if (_chip == null || _selection.value.trim().isNotEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _hideChip());
    });
    _spring = AnimationController(
      vsync: this,
      duration: Motion.base,
    )..addListener(() {
        setState(() {
          _dragOffset =
              _springStart * (1.0 - Motion.enter.transform(_spring.value));
        });
      });
  }

  @override
  void dispose() {
    _hideChip();
    _selection.dispose();
    _spring.dispose();
    super.dispose();
  }

  double _applyResistance(double fingerDx) {
    if (fingerDx <= 0) return 0;
    if (fingerDx <= 40) return fingerDx;
    return 40.0 +
        (_swipeMax - 40.0) * (1.0 - math.exp(-(fingerDx - 40.0) / 32.0));
  }

  void _updateDrag(double globalX) {
    final fingerDx = globalX - (_downGlobalX ?? globalX);
    final next = _applyResistance(fingerDx);
    if (!_crossedThreshold && next >= _swipeTrigger) {
      _crossedThreshold = true;
      HapticFeedback.selectionClick();
    } else if (_crossedThreshold && next < _swipeTrigger) {
      _crossedThreshold = false;
    }
    setState(() => _dragOffset = next);
  }

  void _endDrag() {
    final triggered = _dragOffset >= _swipeTrigger;
    _downGlobalX = null;
    _crossedThreshold = false;
    if (triggered) widget.onReply?.call();
    if (_dragOffset <= 0 || reduceMotion(context)) {
      if (_dragOffset != 0) setState(() => _dragOffset = 0);
      return;
    }
    _springStart = _dragOffset;
    _spring.forward(from: 0);
  }

  /// Tells a reply box where this message sits, so it opens under it.
  void _markAnchor() {
    final box = (_bubbleKey.currentContext ?? _contentKey.currentContext)
        ?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    DeskReplyAnchor.rect = box.localToGlobal(Offset.zero) & box.size;
  }

  OverlayEntry? _chip;
  int _downButtons = 0;

  void _hideChip() {
    _chip?.remove();
    _chip = null;
  }

  /// Desktop: words picked in a message offer a small Reply beside them.
  void _offerReply(Offset at) {
    _hideChip();
    final words = _selection.value.trim();
    if (words.isEmpty || widget.onQuote == null || !mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _chip = OverlayEntry(
      builder: (_) => Positioned(
        left: at.dx - 32,
        top: at.dy + 10,
        child: DeskGlass(
          radius: 10,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: DeskPress(
              label: 'Reply',
              onTap: () {
                final picked = _selection.value.trim();
                _hideChip();
                _markAnchor();
                widget.onQuote?.call(picked.isEmpty ? words : picked);
                DeskReplyAnchor.rect = null;
              },
              builder: (_, state) => Container(
                key: const ValueKey('selection-reply'),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                    color: state.lit ? AppColors.surface3 : null,
                    borderRadius: BorderRadius.circular(7)),
                foregroundDecoration: deskFocusRing(state.focus, 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon('reply', size: 13, color: AppColors.fg2),
                  const SizedBox(width: 6),
                  Text('Reply', style: sans(12.5, color: AppColors.fg1)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_chip!);
  }

  Future<void> _openMenuAt(Offset point) async {
    _hideChip();
    _markAnchor();
    await showMessageContextMenu(
      context,
      point: point,
      text: widget.text,
      selection: _selection.value,
      onReply: widget.onReply,
      onReact: widget.onReact,
      onInfo: widget.onInfo,
      onUnsend: widget.onUnsend,
      onTrack: widget.onTrack,
      at: widget.at,
      onQuote: widget.onQuote,
    );
    // Only a reply picked from this menu opens beside the message.
    DeskReplyAnchor.rect = null;
  }

  void _open([Offset? point]) {
    if (!kMobile && point != null) {
      unawaited(_openMenuAt(point));
      return;
    }
    final targetCtx = _bubbleKey.currentContext ?? _contentKey.currentContext;
    final box = targetCtx?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    // Child controls can also request the menu without a pointer position.
    if (!kMobile) {
      unawaited(_openMenuAt(rect.center));
      return;
    }
    final react = widget.onReact;
    showMessageFocusOverlay(
      context,
      bubbleRect: rect,
      // The copy rides on the message if the list moves under the menu.
      liveRect: () {
        final b = (_bubbleKey.currentContext ?? _contentKey.currentContext)
            ?.findRenderObject() as RenderBox?;
        if (b == null || !b.attached || !b.hasSize) return null;
        return b.localToGlobal(Offset.zero) & b.size;
      },
      // The message itself steps aside while its copy is lifted.
      onLifted: (up) {
        if (mounted && _lifted != up) setState(() => _lifted = up);
      },
      bubbleBuilder: widget.focusBuilder ??
          (ctx) => widget.builder(ctx, () {}, GlobalKey()),
      mine: widget.mine,
      text: visibleMessageWords(widget.text),
      onReply: widget.onReply,
      onReact: react,
      onInfo: widget.onInfo,
      onUnsend: widget.onUnsend,
      onTrack: widget.onTrack,
      quickReactions: react != null ? kMessageReactions : const [],
      moreReactions: react != null ? kMoreReactions : const [],
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSwipe = kMobile && widget.onReply != null;
    final gestures = <Type, GestureRecognizerFactory>{
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
        () => LongPressGestureRecognizer(debugOwner: this),
        (r) => r.onLongPressStart = (details) => _open(details.globalPosition),
      ),
      if (canSwipe)
        _SwipeRightReplyRecognizer:
            GestureRecognizerFactoryWithHandlers<_SwipeRightReplyRecognizer>(
          () => _SwipeRightReplyRecognizer(debugOwner: this),
          (r) {
            r.onDown = (d) {
              _spring.stop();
              _downGlobalX = d.globalPosition.dx;
            };
            r.onStart = (d) {
              _spring.stop();
              _downGlobalX ??= d.globalPosition.dx;
              _updateDrag(d.globalPosition.dx);
            };
            r.onUpdate = (d) => _updateDrag(d.globalPosition.dx);
            r.onEnd = (_) => _endDrag();
            r.onCancel = _endDrag;
          },
        ),
    };

    final child = _LiftScope(
      lifted: _lifted,
      child: KeyedSubtree(
        key: _contentKey,
        child: widget.builder(context, _open, _bubbleKey),
      ),
    );
    final progress = (_dragOffset / _swipeTrigger).clamp(0.0, 1.0);
    final armed = _dragOffset >= _swipeTrigger;

    final detector = RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: gestures,
      child: Stack(
        alignment: Alignment.centerLeft,
        clipBehavior: Clip.none,
        children: [
          if (progress > 0.001)
            Positioned(
              left: 4,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.5 + 0.5 * progress,
                  // Phone: a bare glyph, fg3 idle and fg1 once armed.
                  child: kMobile
                      ? SizedBox.square(
                          key: const ValueKey('swipe-reply-glyph'),
                          dimension: 44,
                          child: Center(
                            child: Icon(
                              SnippetIcons.arrowElbowUpLeft,
                              size: 20,
                              color: armed ? AppColors.fg1 : AppColors.fg3,
                            ),
                          ),
                        )
                      : Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color:
                                armed ? AppColors.accentBg : AppColors.surface2,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            SnippetIcons.arrowElbowUpLeft,
                            size: 16,
                            color: armed ? AppColors.accent : AppColors.fg3,
                          ),
                        ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: child,
          ),
        ],
      ),
    );
    // Bubbles keep swipe-to-reply; back swipe still works from the edge and gaps.
    if (kMobile) return canSwipe ? BackSwipeYield(child: detector) : detector;
    return _MessageMenuScope(
      selection: _selection,
      child: Listener(
        onPointerUp: (e) {
          if (widget.onQuote == null || _downButtons != kPrimaryMouseButton) {
            return;
          }
          final at = e.position;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _offerReply(at);
          });
        },
        onPointerDown: (e) {
          _downButtons = e.buttons;
          if (e.buttons != kSecondaryMouseButton) return;
          // Let a right-click's own word selection land first.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _openMenuAt(e.position);
          });
        },
        child: MessageStop(onMenu: _openMenuAt, child: detector),
      ),
    );
  }
}

/// Only claims clearly-horizontal rightward drags away from the left screen edge.
class _SwipeRightReplyRecognizer extends HorizontalDragGestureRecognizer {
  _SwipeRightReplyRecognizer({super.debugOwner});

  static const double _edgeGuard = 24.0;

  final Map<int, Offset> _downPositions = <int, Offset>{};
  Offset _lastTotal = Offset.zero;
  bool _accepted = false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent && event.position.dx < _edgeGuard) {
      return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downPositions[event.pointer] = event.position;
    _lastTotal = Offset.zero;
    super.addAllowedPointer(event);
  }

  @override
  void acceptGesture(int pointer) {
    _accepted = true;
    super.acceptGesture(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _accepted = false;
    _downPositions.remove(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _accepted = false;
    _downPositions.remove(pointer);
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_accepted && event is PointerMoveEvent) {
      final start = _downPositions[event.pointer];
      if (start != null) {
        final total = event.position - start;
        _lastTotal = total;
        final slop = gestureSettings?.touchSlop ?? kTouchSlop;
        if (total.dx < -slop ||
            (total.dy.abs() > slop && total.dy.abs() * 1.2 >= total.dx)) {
          resolve(GestureDisposition.rejected);
          return;
        }
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      _lastTotal.dx > _lastTotal.dy.abs() * 1.5 &&
      super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind, deviceTouchSlop);
}

/// Who reacted with what; tapping your own row removes it.
void showReactionPeople(BuildContext context, List<ReactionGroup> reactions,
    {ValueChanged<String>? onReact}) {
  if (!kMobile) {
    _showReactionPeopleChip(context, reactions, onReact: onReact);
    return;
  }
  final canRemove = onReact != null && reactions.any((r) => r.mine);
  showAppSheet(context,
      title: 'Reactions',
      subtitle: canRemove ? 'Tap your reaction to remove it' : null,
      child: Builder(
        builder: (sheet) => Column(mainAxisSize: MainAxisSize.min, children: [
          for (final r in reactions)
            InkWell(
              onTap: canRemove && r.mine
                  ? () {
                      Navigator.of(sheet).maybePop();
                      onReact(r.name);
                    }
                  : null,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.centerLeft,
                padding:
                    EdgeInsets.symmetric(horizontal: kMobile ? 0 : S.s16, vertical: S.s8),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                          width: 32,
                          child: Text(messageReactionEmoji(r.name),
                              style: emojiTextStyle(18))),
                      Expanded(
                        child: Text(
                          r.actors.map(reactionActorLabel).join(', '),
                          style: sans(14, height: 1.4, color: AppColors.fg2),
                        ),
                      ),
                    ]),
              ),
            ),
        ]),
      ));
}

/// Reactions on a bubble: one small pill with up to three emoji and a count
/// only past one, tucked half onto the bubble's top-right corner and ringed
/// in the page colour so it reads as a tab. Tap it to see who reacted. On
/// desktop it ends the author line, with an add button on hover.
class ReactionTuck extends StatefulWidget {
  const ReactionTuck({
    super.key,
    required this.child,
    required this.reactions,
    required this.mine,
    required this.onReact,
    this.inset = -6,
  });

  final Widget child;
  final List<ReactionGroup> reactions;
  final bool mine;
  final ValueChanged<String> onReact;

  /// From the bubble's right edge; negative hangs the pill past it.
  final double inset;

  static double get pillHeight => kMobile ? 24 : 22;

  /// How much of the pill sits on the bubble.
  static const double onBubble = 8;

  @override
  State<ReactionTuck> createState() => _ReactionTuckState();
}

class _ReactionTuckState extends State<ReactionTuck> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.reactions;
    if (r.isEmpty) return widget.child;
    final h = ReactionTuck.pillHeight;
    final pill = ReactionPill(
      reactions: r,
      onTap: () => showReactionPeople(context, r, onReact: widget.onReact),
    );
    final add = kMobile
        ? null
        : KeyFocusWithin(
            builder: (_, focused) => IgnorePointer(
            ignoring: !_hover,
            child: AnimatedOpacity(
              opacity: _hover || focused ? 1 : 0,
              duration: const Duration(milliseconds: 120),
              child: Builder(
                builder: (anchor) => _TuckAdd(
                  size: h,
                  onTap: () =>
                      showReactionPicker(anchor, onReact: widget.onReact),
                ),
              ),
            ),
          ));
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (add != null && widget.mine) ...[add, const SizedBox(width: 4)],
        pill,
        if (add != null && !widget.mine) ...[const SizedBox(width: 4), add],
      ],
    );
    if (kMobile) {
      return Stack(clipBehavior: Clip.none, children: [
        Padding(
          padding: EdgeInsets.only(top: h - ReactionTuck.onBubble),
          child: widget.child,
        ),
        Positioned(top: 0, right: widget.inset, child: row),
      ]);
    }
    // Desktop: under the bubble, on its writer's side.
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            widget.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [widget.child, const SizedBox(height: 4), row],
      ),
    );
  }
}

// Give each detector its own space without moving the author-line artwork.
Widget _reactionTarget(Widget ink) => kMobile
    ? ink
    : ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        child: Align(
          alignment: Alignment.topRight,
          widthFactor: 1,
          heightFactor: 1,
          child: ink,
        ),
      );

/// The pill itself: page-coloured ring, s3 fill, emoji 13 and an 11/400
/// count. Your own reaction gives the pill no colour, only the people
/// sheet says whose is whose.
class ReactionPill extends StatelessWidget {
  const ReactionPill({super.key, required this.reactions, required this.onTap});

  final List<ReactionGroup> reactions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sorted = [...reactions]..sort((a, b) => b.count.compareTo(a.count));
    final shown = sorted.take(3).toList();
    final total = reactions.fold<int>(0, (n, g) => n + g.count);
    final h = ReactionTuck.pillHeight;
    final people = [
      for (final g in reactions)
        '${messageReactionEmoji(g.name)} ${g.actors.map(reactionActorLabel).join(', ')}'
    ].join('\n');
    Widget pill = Semantics(
      button: true,
      label: '${shown.map((g) => messageReactionEmoji(g.name)).join(' ')}'
          '${total > 1 ? ' $total' : ''}',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: _reactionTarget(
          Container(
            height: h,
            padding: EdgeInsets.symmetric(
                horizontal: total > 1 ? (kMobile ? 8 : 6) : (kMobile ? 5 : 4)),
            // Desktop: it sits under the bubble, not on it, so a plain fill
            // and no ring; yours is tinted the colour of your bubbles.
            decoration: kMobile
                ? BoxDecoration(
                    color: AppColors.surface3,
                    borderRadius: BorderRadius.circular(h / 2),
                    border: Border.all(color: AppColors.pageBg, width: 2),
                  )
                : BoxDecoration(
                    color: reactions.any((g) => g.mine)
                        ? Desk.yourBubble
                        : Desk.choiceFill,
                    borderRadius: BorderRadius.circular(h / 2),
                  ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final g in shown)
                Text(messageReactionEmoji(g.name),
                    style: emojiTextStyle(14)),
              if (total > 1) ...[
                const SizedBox(width: 3),
                Text('$total',
                    style: sans(kMobile ? 10 : 11.5,
                        height: 1, color: AppColors.fg2, tabular: true)),
              ],
            ]),
          ),
        ),
      ),
    );
    if (!kMobile && people.trim().isNotEmpty) {
      pill = Tooltip(
        message: people,
        waitDuration: const Duration(milliseconds: 400),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(6),
          boxShadow: overlayShadow,
        ),
        textStyle: sans(12, height: 16 / 12, color: AppColors.fg1),
        child: pill,
      );
    }
    return MouseRegion(cursor: SystemMouseCursors.click, child: pill);
  }
}

class _TuckAdd extends StatelessWidget {
  const _TuckAdd({required this.size, required this.onTap});
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Add reaction',
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: TapDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: _reactionTarget(
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Desk.choiceFill,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Icon(snippetGlyphs['smile-plus']!,
                      size: 13, color: AppColors.fg2),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Desktop reaction chip (MSG-05): 24 high, radius 12, s2; icon 14 and
/// count 12/400 fg2. Your own reaction steps up to s3 (a tone, not a
/// colour). Hover or press shows who reacted in an s3 tooltip.
class DeskReactionChip extends StatelessWidget {
  const DeskReactionChip({super.key, required this.group, required this.onTap})
      : _add = false,
        more = 0;
  const DeskReactionChip.add({super.key, required this.onTap})
      : group = null,
        _add = true,
        more = 0;

  /// The "+3" pill, 24 x 40, standing in for chips past the cap.
  const DeskReactionChip.more(
      {super.key, required this.more, required this.onTap})
      : group = null,
        _add = false;

  final ReactionGroup? group;
  final VoidCallback onTap;
  final bool _add;
  final int more;

  Widget _face() {
    final g = group;
    if (_add) {
      return SizedBox(
        width: 18,
        height: 16,
        child: Stack(clipBehavior: Clip.none, children: [
          Icon(snippetGlyphs['smile']!,
              size: 14, color: AppColors.fg2),
          Positioned(
              right: 0,
              top: 0,
              child: Icon(SnippetIcons.plus, size: 9, color: AppColors.fg2)),
        ]),
      );
    }
    if (g == null) {
      return Text('+$more',
          style: sans(12, tabular: true, color: AppColors.fg2));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(messageReactionEmoji(g.name), style: emojiTextStyle(13)),
      const SizedBox(width: 4),
      Text('${g.count}', style: sans(12, tabular: true, color: AppColors.fg2)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final g = group;
    final mine = g?.mine ?? false;
    final fill = mine ? AppColors.surface3 : AppColors.surface2;
    final label = _add
        ? 'Add reaction'
        : g == null
            ? '$more more reactions'
            : '${messageReactionEmoji(g.name)} ${g.count}';
    Widget chip = Semantics(
      button: true,
      selected: mine,
      label: label,
      excludeSemantics: true,
      child: HoverSurface(
        radius: 12,
        rest: fill,
        hoverColor: mine ? AppColors.line : AppColors.surface3,
        onTap: onTap,
        child: SizedBox(
          height: 24,
          width: g == null && !_add ? 40 : null,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: g == null ? 0 : 8),
            child: Center(widthFactor: 1, child: _face()),
          ),
        ),
      ),
    );
    if (g != null && g.actors.isNotEmpty) {
      chip = Tooltip(
        message: g.actors.map(reactionActorLabel).join(', '),
        triggerMode: TooltipTriggerMode.longPress,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(6),
          boxShadow: overlayShadow,
        ),
        textStyle: sans(12, height: 16 / 12, color: AppColors.fg1),
        child: chip,
      );
    }
    return chip;
  }
}

/// Desktop reactions under a message (MSG-05): chips 8 apart, at most
/// [cap] shown with the rest folded into a "+n" pill, then the add chip.
class DeskReactionRow extends StatefulWidget {
  const DeskReactionRow({
    super.key,
    required this.reactions,
    required this.onReact,
    this.cap = 5,
    this.alignment = WrapAlignment.start,
  });

  final List<ReactionGroup> reactions;
  final ValueChanged<String> onReact;
  final int cap;
  final WrapAlignment alignment;

  @override
  State<DeskReactionRow> createState() => _DeskReactionRowState();
}

class _DeskReactionRowState extends State<DeskReactionRow> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.reactions;
    final fold = !_all && r.length > widget.cap;
    final shown = fold ? r.take(widget.cap - 1).toList() : r;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: widget.alignment,
      children: [
        for (final g in shown)
          DeskReactionChip(group: g, onTap: () => widget.onReact(g.name)),
        if (fold)
          DeskReactionChip.more(
              more: r.length - shown.length,
              onTap: () => setState(() => _all = true)),
        Builder(
            builder: (anchor) => DeskReactionChip.add(
                onTap: () =>
                    showReactionPicker(anchor, onReact: widget.onReact))),
      ],
    );
  }
}


/// Desktop: who reacted, in a small flat chip sized to its words, just above
/// the reaction it came from, with the thin edge every menu has. Your own
/// reaction is a row you can click to take it back.
void _showReactionPeopleChip(BuildContext anchor, List<ReactionGroup> reactions,
    {ValueChanged<String>? onReact}) {
  final box = anchor.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(anchor, rootOverlay: true)
      .context
      .findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
  final screen = overlay.size;
  // Right edge on the pill's right edge; above it, or below near the top.
  final right = (screen.width - origin.dx - box.size.width).clamp(8.0, screen.width - 8);
  final above = origin.dy > 80;
  showGeneralDialog<void>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration: Motion.quick,
    pageBuilder: (ctx, _, __) => Stack(children: [
      Positioned(
        right: right,
        top: above ? null : origin.dy + box.size.height + 4,
        bottom: above ? screen.height - origin.dy + 4 : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Material(
            key: const ValueKey('reaction-people-chip'),
            color: AppColors.surface2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(R.of(8)),
              side: BorderSide(
                  color: AppColors.panelOutline, width: AppColors.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in reactions)
                    _PeopleRow(
                      group: r,
                      onRemove: onReact != null && r.mine
                          ? () {
                              Navigator.of(ctx).maybePop();
                              onReact(r.name);
                            }
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ]),
  );
}

class _PeopleRow extends StatelessWidget {
  const _PeopleRow({required this.group, this.onRemove});
  final ReactionGroup group;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(messageReactionEmoji(group.name), style: emojiTextStyle(15)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(group.actors.map(reactionActorLabel).join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(12, height: 16 / 12, color: AppColors.fg1)),
        ),
      ]),
    );
    final remove = onRemove;
    if (remove == null) return row;
    return Tooltip(
      message: 'Click to remove yours',
      waitDuration: const Duration(milliseconds: 400),
      child: HoverSurface(
        radius: 4,
        onTap: remove,
        child: row,
      ),
    );
  }
}

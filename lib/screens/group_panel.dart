import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../mochi.dart';
import '../models.dart';
import '../presence.dart';
import '../theme.dart';
import '../widgets.dart';

/// Small panel text must stay readable on the quiet desktop surfaces; fg3 is
/// too faint there, so the panel uses a step between fg2 and fg3.
Color get _muted => Color.lerp(AppColors.fg2, AppColors.fg3, 0.25)!;

/// The small lead mark shown inline after a group member's name. Its layout
/// size follows the surrounding text scaler, so system text scaling keeps the
/// same proportions on desktop and phone widths.
class GroupLeadCrown extends StatelessWidget {
  const GroupLeadCrown({super.key, required this.textSize});

  final double textSize;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.textScalerOf(context).scale(textSize);
    return Semantics(
      label: 'Group lead',
      child: Tooltip(
        message: 'Group lead',
        excludeFromSemantics: true,
        child:
            AppIcon('crown', size: size, color: AppColors.accent, filled: true),
      ),
    );
  }
}

/// A member name with the lead crown immediately after the visible text. The
/// loose flexible text ellipsizes before the crown, keeping the mark visible
/// for long names without pushing it to the far edge for short names.
class GroupPanelMemberName extends StatelessWidget {
  const GroupPanelMemberName({
    super.key,
    required this.name,
    required this.style,
    this.isLead = false,
  });

  final String name;
  final TextStyle style;
  final bool isLead;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            fit: FlexFit.loose,
            child: Text(name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
          if (isLead) ...[
            SizedBox(width: S.s6),
            GroupLeadCrown(textSize: style.fontSize ?? 14),
          ],
        ],
      );
}

/// Desktop group panel hero: a compact group mark, title, and count line.
class GroupPanelHero extends StatelessWidget {
  const GroupPanelHero({
    super.key,
    required this.group,
    required this.title,
    this.trailing,
  });

  final GroupSummary group;
  final String title;
  final Widget? trailing;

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
    'Dec'
  ];

  String get _sub {
    final n = group.members.length;
    final count = '$n ${n == 1 ? 'member' : 'members'}';
    final t = DateTime.tryParse(group.createdAt)?.toLocal();
    return t == null
        ? count
        : '$count · since ${t.day} ${_months[t.month - 1]}';
  }

  Widget _mark() {
    final ids = group.agentIds;
    if (ids.isEmpty) {
      return Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          shape: BoxShape.circle,
        ),
        child: AppIcon('users', size: 20, color: AppColors.fg2),
      );
    }
    return SizedBox.square(
      dimension: 40,
      child: ClipOval(child: AgentMochi(ids.first, size: 40)),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(S.of(18), S.s8, S.s12, S.s12),
        child: Row(children: [
          _mark(),
          SizedBox(width: S.of(10)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(17,
                        weight: FontWeight.w500,
                        height: 22 / 17,
                        color: AppColors.fg1)),
                SizedBox(height: S.s2),
                Text(_sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, height: 16 / 12, color: _muted)),
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: S.s8), trailing!],
        ]),
      );
}

/// One connected group of rows in the desktop group panel. The section owns
/// the surface and hairlines; rows paint only their flat hover/focus shift.
class GroupPanelSection extends StatelessWidget {
  const GroupPanelSection({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.top = 0,
    this.bottom = 20,
  });

  final List<Widget> children;
  final String? header;
  final String? footer;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final n = children.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(S.s8, top, S.s8, bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (header != null && header!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Semantics(
                header: true,
                child: Text(header!,
                    style: sans(12, height: 16 / 12, color: _muted)),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.of(10)),
            child: Container(
              color: AppColors.surface2,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < n; i++) ...[
                    if (i > 0)
                      Container(
                        height: 1,
                        color: AppColors.fg1.withValues(alpha: 0.06),
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
          if (footer != null && footer!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Text(footer!,
                  style: sans(12, height: 16 / 12, color: _muted)),
            ),
        ],
      ),
    );
  }
}

/// A single action/control row in a [GroupPanelSection]. Single-line rows are
/// 44px minimum; rows with a subtitle are 56px minimum.
class GroupPanelRow extends StatefulWidget {
  const GroupPanelRow({
    super.key,
    required this.label,
    this.sub,
    this.icon,
    this.leading,
    this.value,
    this.trailing,
    this.onTap,
    this.chevron = false,
    this.danger = false,
  });

  final String label;
  final String? sub;
  final String? icon;
  final Widget? leading;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final bool danger;

  @override
  State<GroupPanelRow> createState() => _GroupPanelRowState();
}

class _GroupPanelRowState extends State<GroupPanelRow> {
  bool _hover = false;
  bool _focus = false;

  Widget? get _leading {
    final custom = widget.leading;
    if (custom != null) return custom;
    final icon = widget.icon;
    if (icon == null) return null;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.fg1.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(R.of(7)),
      ),
      child: AppIcon(icon,
          size: 15, color: widget.danger ? AppColors.danger : AppColors.fg2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSub = (widget.sub ?? '').isNotEmpty;
    final active = _hover || _focus;
    final lead = _leading;
    final content = AnimatedContainer(
      duration: Motion.quick,
      curve: Motion.enter,
      color: active ? AppColors.surface3 : Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: hasSub ? 56 : 44),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: S.of(10), vertical: hasSub ? 9 : 8),
          child: Row(children: [
            if (lead != null) ...[
              SizedBox(
                width: 28,
                height: 28,
                child: Center(child: lead),
              ),
              SizedBox(width: S.of(10)),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13,
                          weight: FontWeight.w500,
                          height: 18 / 13,
                          color: widget.danger
                              ? AppColors.danger
                              : AppColors.fg1)),
                  if (hasSub) ...[
                    const SizedBox(height: 2),
                    Text(widget.sub!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, height: 16 / 12, color: _muted)),
                  ],
                ],
              ),
            ),
            if ((widget.value ?? '').isNotEmpty) ...[
              SizedBox(width: S.s8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 128),
                child: Text(widget.value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: sans(12, height: 16 / 12, color: _muted)),
              ),
            ],
            if (widget.trailing != null) ...[
              SizedBox(width: S.s8),
              widget.trailing!,
            ],
            if (widget.chevron) ...[
              SizedBox(width: S.s6),
              AppIcon('chevron-right', size: 14, color: _muted),
            ],
          ]),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: widget.onTap == null
          ? content
          : InkWell(
              onTap: widget.onTap,
              onFocusChange: (v) => setState(() => _focus = v),
              splashFactory: NoSplash.splashFactory,
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              child: content,
            ),
    );
  }
}

/// A member row: a 28px leading slot, the member name (with a crown for the
/// group lead), and presence trailing. Removal appears only on hover, row
/// focus, keyboard focus, or long press; an ordinary row tap is never
/// destructive.
class GroupPanelMemberRow extends StatefulWidget {
  const GroupPanelMemberRow({
    super.key,
    required this.avatar,
    required this.name,
    this.isLead = false,
    this.status,
    this.onRemove,
  });

  final Widget avatar;
  final String name;
  final bool isLead;
  final Widget? status;
  final VoidCallback? onRemove;

  @override
  State<GroupPanelMemberRow> createState() => _GroupPanelMemberRowState();
}

class _GroupPanelMemberRowState extends State<GroupPanelMemberRow> {
  bool _hover = false;
  bool _rowFocus = false;
  bool _buttonFocus = false;
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final canRemove = widget.onRemove != null;
    final showRemove =
        canRemove && (_hover || _rowFocus || _buttonFocus || _revealed);
    final active = _hover || _rowFocus || _buttonFocus;
    return Focus(
      canRequestFocus: canRemove,
      onFocusChange: (v) => setState(() => _rowFocus = v),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress:
              canRemove ? () => setState(() => _revealed = true) : null,
          child: AnimatedContainer(
            duration: Motion.quick,
            curve: Motion.enter,
            color: active ? AppColors.surface3 : Colors.transparent,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding:
                    EdgeInsets.symmetric(horizontal: S.of(10), vertical: 6),
                child: Row(children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: Center(child: widget.avatar),
                      ),
                    ),
                  ),
                  SizedBox(width: S.of(10)),
                  Expanded(
                    child: GroupPanelMemberName(
                      name: widget.name,
                      isLead: widget.isLead,
                      style: sans(13,
                          weight: FontWeight.w500,
                          height: 18 / 13,
                          color: AppColors.fg1),
                    ),
                  ),
                  SizedBox(width: S.s8),
                  if (canRemove)
                    ConstrainedBox(
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      child: Stack(
                        alignment: Alignment.centerRight,
                        children: [
                          Opacity(
                            opacity: showRemove ? 0 : 1,
                            child: widget.status ??
                                const SizedBox(width: 32, height: 32),
                          ),
                          Positioned(
                            right: 0,
                            child: IgnorePointer(
                              ignoring: !showRemove,
                              child: Opacity(
                                opacity: showRemove ? 1 : 0,
                                child: Focus(
                                  skipTraversal: true,
                                  onFocusChange: (v) =>
                                      setState(() => _buttonFocus = v),
                                  child: _RemoveMemberButton(
                                      onTap: widget.onRemove!),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    widget.status ?? const SizedBox.shrink(),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RemoveMemberButton extends StatelessWidget {
  const _RemoveMemberButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): onTap,
          const SingleActivator(LogicalKeyboardKey.space): onTap,
        },
        child: Tooltip(
          message: 'Remove from group',
          child: Semantics(
            button: true,
            label: 'Remove from group',
            child: InkResponse(
              onTap: onTap,
              radius: 18,
              child: SizedBox(
                width: 32,
                height: 32,
                child:
                    Center(child: AppIcon('x', size: 14, color: AppColors.fg2)),
              ),
            ),
          ),
        ),
      );
}

/// A member's live state: a dot and one word, from presence.
class GroupMemberStatus extends StatelessWidget {
  const GroupMemberStatus(
      {super.key, required this.client, required this.member});

  final DaemonClient client;
  final GroupMember member;

  @override
  Widget build(BuildContext context) {
    if (member.isHuman) return _chip('Online', AppColors.ok);
    final store = client.presence;
    return ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        final p = store.presenceForAgentId(member.id);
        final word = p == null ? '' : PresenceStore.chatWord(p);
        if (word.isEmpty) return _chip('Idle', AppColors.fg4);
        return _chip(
            word == 'working'
                ? 'Working'
                : word[0].toUpperCase() + word.substring(1),
            word == 'working' ? AppColors.accent : AppColors.run);
      },
    );
  }

  Widget _chip(String text, Color dot) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          SizedBox(width: S.s6),
          Text(text, style: sans(12, height: 16 / 12, color: _muted)),
        ],
      );
}

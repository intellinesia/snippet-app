import 'package:flutter/material.dart';

import '../markdown_preview.dart' show markdownPreviewSpan, plainPreview;
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import 'controls.dart';
import 'morph.dart';
import 'tokens.dart';

/// An agent asking the user something: who, an amber dot, the question as
/// prose and two answer pills. Never collapsed.
class MkAskCard extends StatelessWidget {
  const MkAskCard({
    super.key,
    required this.avatar,
    required this.who,
    required this.question,
    this.time,
    this.primary = 'Go ahead',
    this.secondary = 'Not yet',
    this.onPrimary,
    this.onSecondary,
    this.onOpen,
    this.inThread = false,
    this.extra,
  });
  final Widget avatar;
  final String who;
  final String question;
  final String? time;
  final String primary;

  /// Null leaves one full-width primary pill.
  final String? secondary;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;
  final VoidCallback? onOpen;

  /// Inside a chat thread: surface2, 16.5 prose, no outer margin.
  final bool inThread;

  /// Optional widget under the question (a reply field, options).
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: EdgeInsets.fromLTRB(16, 16, 16, inThread ? 14 : 14),
      decoration: BoxDecoration(
        color: inThread ? AppColors.surface2 : AppColors.surface1,
        borderRadius: BorderRadius.circular(inThread ? 22 : MK.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            SizedBox.square(dimension: inThread ? 22 : 28, child: avatar),
            const SizedBox(width: 8),
            // A Flexible beside a Spacer splits the free space, so the time
            // would float mid-card; the nested Row keeps it at the edge.
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Text(who,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13.5, color: AppColors.fg2)),
                ),
                const SizedBox(width: 8),
                Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                        color: MK.amber, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text('needs you', style: sans(13.5, color: AppColors.fg3)),
              ]),
            ),
            if (time != null) ...[
              const SizedBox(width: 8),
              Text(time!, style: mkTime()),
            ],
          ]),
          const SizedBox(height: 10),
          Text(question, style: mkAskProse(size: inThread ? 16.5 : 18.5)),
          if (extra != null) ...[const SizedBox(height: 10), extra!],
          const SizedBox(height: 12),
          Row(children: [
            if (secondary != null) ...[
              Expanded(
                  child: MkPill(secondary!, onTap: onSecondary, expand: true)),
              const SizedBox(width: 8),
            ],
            Expanded(
                child: MkPill(primary,
                    tone: MkPillTone.primary, onTap: onPrimary, expand: true)),
          ]),
        ],
      ),
    );
    return Semantics(
      container: true,
      label: '$who needs you',
      child: TapDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: onOpen,
        child: card,
      ),
    );
  }
}

/// A working agent as a 150 wide tile: character, name, what it is doing
/// and the morphing indicator in the corner.
class MkWorkingTile extends StatelessWidget {
  const MkWorkingTile({
    super.key,
    required this.avatar,
    required this.name,
    this.subtitle,
    this.working = true,
    this.needsYou = false,
    this.unread = 0,
    this.onTap,
    this.onLongPress,
  });
  final Widget avatar;
  final String name;

  /// Unread chat messages; the count sits on the avatar's corner so the
  /// name keeps its width at large text sizes.
  final int unread;
  final String? subtitle;
  final bool working;
  final bool needsYou;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: [
        name,
        if (subtitle != null) plainPreview(subtitle!),
        if (working) 'working',
        if (unread > 0) '$unread unread',
      ].join(', '),
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          width: 150,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Stack(children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(clipBehavior: Clip.none, children: [
                  SizedBox.square(dimension: 44, child: avatar),
                  if (unread > 0)
                    Positioned(
                      left: 28,
                      top: -6,
                      // A ring in the tile colour lifts the count off the face.
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                            color: AppColors.surface1,
                            borderRadius: BorderRadius.circular(R.pill)),
                        child: MkUnreadBadge(count: unread),
                      ),
                    ),
                ]),
                const SizedBox(height: 8),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(14.5, weight: W.label, color: AppColors.fg1)),
                const SizedBox(height: 3),
                Text.rich(
                    markdownPreviewSpan(
                        subtitle ?? '', sans(12.5, color: AppColors.fg3)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
            Positioned(
              top: 0,
              right: 0,
              child: needsYou
                  ? Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                          color: MK.amber, shape: BoxShape.circle))
                  : working
                      ? const MkMorph(size: 14)
                      : const SizedBox.shrink(),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The accent unread count a conversation row or tile carries.
class MkUnreadBadge extends StatelessWidget {
  const MkUnreadBadge({super.key, required this.count, this.badgeKey});

  final int count;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) => Container(
        key: badgeKey,
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.accent,
          borderRadius: BorderRadius.circular(R.pill),
        ),
        child: Text(
          count > 99 ? '99+' : '$count',
          maxLines: 1,
          style: mono(12,
              height: 16 / 12,
              weight: FontWeight.w600,
              color: AppColors.accentFg),
        ),
      );
}

/// Leading state mark for session and task rows: morph while working, a
/// tick in a surface3 disc when completed, an x ring when failed, an empty
/// ring when open, amber dot when it needs the user.
enum MkState { working, done, failed, open, needsYou, idle }

class MkStateMark extends StatelessWidget {
  const MkStateMark(this.state, {super.key, this.size = 22});
  final MkState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = size;
    final mark = switch (state) {
      MkState.working => MkMorph(size: s * 0.82),
      MkState.needsYou => Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: MK.amber, shape: BoxShape.circle)),
      MkState.done => Container(
          width: s,
          height: s,
          decoration:
              BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
          child: Center(
              child: AppIcon('check', size: s * 0.58, color: AppColors.fg2)),
        ),
      MkState.failed => Container(
          width: s,
          height: s,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.fg3, width: 1.5)),
          child:
              Center(child: AppIcon('x', size: s * 0.55, color: AppColors.fg3)),
        ),
      MkState.open => Container(
          width: s,
          height: s,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.fg3, width: 1.5)),
        ),
      MkState.idle => const SizedBox.shrink(),
    };
    return SizedBox.square(dimension: s, child: Center(child: mark));
  }
}

/// An inline notice on a page or above the composer: offline, disconnected,
/// a cold session. A 20 icon in a 24 slot, a 15 line with an optional 13.5
/// line under it, and one text action centred on the right with a 48 target.
class MkNotice extends StatelessWidget {
  const MkNotice({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
    this.actionKey,
    this.actionBusy = false,
    this.margin = const EdgeInsets.fromLTRB(16, 8, 16, 8),
  });

  final Key? actionKey;

  /// The action is working: its word stays and a spinner sits before it.
  final bool actionBusy;

  final String icon;
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final hasAction = action != null;
    return Container(
      margin: margin,
      constraints: const BoxConstraints(minHeight: 56),
      padding: hasAction
          ? const EdgeInsets.fromLTRB(16, 4, 4, 4)
          : const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(MK.groupRadius),
      ),
      child: Row(children: [
        SizedBox.square(
          dimension: 24,
          child: Center(child: AppIcon(icon, size: 20, color: AppColors.fg2)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: sans(15, height: 20 / 15, color: AppColors.fg1)),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subtitle!,
                    style: sans(13.5, height: 18 / 13.5, color: AppColors.fg3)),
              ],
            ],
          ),
        ),
        if (hasAction)
          Semantics(
            button: true,
            enabled: onAction != null,
            excludeSemantics: true,
            label: action,
            child: TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              child: ConstrainedBox(
                key: actionKey,
                constraints: BoxConstraints(
                    minWidth: 48, minHeight: kAndroidLook ? 48 : 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (actionBusy) ...[
                        Spinner(size: 13, color: AppColors.fg2),
                        const SizedBox(width: 8),
                      ],
                      Text(action!,
                          maxLines: 1,
                          softWrap: false,
                          style: sans(15,
                              weight: W.label,
                              color: onAction == null && !actionBusy
                                  ? AppColors.fg3
                                  : AppColors.fg1)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

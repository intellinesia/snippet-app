import 'package:flutter/material.dart';

import '../api.dart';
import '../desk/resize_band.dart';
import '../desk_tokens.dart';
import '../shell_panel.dart';
import '../media_views.dart';
import '../models.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../tool_sheet.dart';
import '../widgets.dart';
import 'agent_view_mode.dart';
import 'lead/coordination_agent_detail.dart';
import 'session.dart' show SessionScreen;
import '../desk/desk_rows.dart' show deskLimitText;
import 'shell_models.dart';
import 'shell_nav.dart';
import 'shell_window_bar.dart';
import '../tap_detector.dart';
import '../fill_decoration.dart';

/// The container surface for a desktop split pane with corner rounding and drop highlight.
class PaneSurface extends StatelessWidget {
  final ShellPane pane;
  final Widget child;
  final bool droppable;
  final bool roundRight;

  const PaneSurface({
    super.key,
    required this.pane,
    required this.child,
    this.droppable = false,
    this.roundRight = false,
  });

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return ClipRect(
      child: ColoredBox(
        color: !kMobile
            ? Colors.transparent
            : pane == ShellPane.right
                ? AppColors.windowBg
                : readingBg,
        child: Stack(fit: StackFit.expand, children: [
          pane == ShellPane.right && !kMobile
              ? Theme(
                  data: Theme.of(context)
                      .copyWith(scaffoldBackgroundColor: Colors.transparent),
                  child: child)
              : child,
          if (droppable)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: AppColors.accent, width: kPaneActiveStroke),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Affordance to re-open a collapsed pane.
class CollapsedPaneStub extends StatelessWidget {
  final ShellPane pane;
  final VoidCallback onExpand;

  const CollapsedPaneStub({
    super.key,
    required this.pane,
    required this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: IconBtn(
        'chevron-right',
        size: 28,
        iconSize: 14,
        tooltip: 'Show pane',
        onTap: onExpand,
      ),
    );
  }
}

/// Placeholder displayed when a pane has no active tabs.
class EmptyPaneHint extends StatelessWidget {
  final String message;

  const EmptyPaneHint({
    super.key,
    this.message = 'Drop a tab here to open it on this side.',
  });

  @override
  Widget build(BuildContext context) =>
      EmptyState(title: 'No tabs here', body: message, character: '07');
}

/// The right pane with the divider that resizes it on its left.
class PaneResizeHandle extends StatefulWidget {
  final void Function(double deltaDx) onResize;
  final Widget child;

  const PaneResizeHandle({
    super.key,
    required this.onResize,
    required this.child,
  });

  @override
  State<PaneResizeHandle> createState() => _PaneResizeHandleState();
}

class _PaneResizeHandleState extends State<PaneResizeHandle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: kPaneSplitHandleWidth,
              child: ColoredBox(
                // On a fill, or the wallpaper shows through on a phone.
                color: kMobile ? AppColors.windowBg : Colors.transparent,
                child: ColoredBox(
                  color: _hover
                      ? kPaneSeamHoverColor
                      : kMobile
                          ? AppColors.line.withValues(alpha: 0.65)
                          : Desk.panelEdge,
                ),
              ),
            ),
            widget.child,
          ],
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: kMobile ? kPaneSplitHandleWidth : null,
          child: ResizeBand(
            edge: Alignment.centerLeft,
            clearTop: 44,
            line: false,
            onHover: (v) => setState(() => _hover = v),
            onDrag: widget.onResize,
          ),
        ),
      ]);
}

/// Drag feedback ghost for a session readout chip.
class ReadoutDragFeedback extends StatelessWidget {
  final RightTab tab;

  const ReadoutDragFeedback({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: S.of(10)),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(R.md),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(tab.icon, size: 13, color: AppColors.accent),
          SizedBox(width: S.of(7)),
          Text(tab.label, style: sans(13, color: AppColors.fg1)),
        ]),
      ),
    );
  }
}

/// One readout tab (Lanes / Checkpoints / Usage / an agent) in a pane strip.
class ReadoutChip extends StatelessWidget {
  final ShellPane pane;
  final RightTab tab;
  final bool active;
  final double width;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onDragStarted;
  final void Function(DraggableDetails) onDragEnd;

  bool get pinned => tab.panel == RightPanel.files;

  const ReadoutChip({
    super.key,
    required this.pane,
    required this.tab,
    required this.active,
    required this.width,
    required this.onTap,
    required this.onClose,
    required this.onDragStarted,
    required this.onDragEnd,
    this.compact = false,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final chip = TapDetector(
      onTap: onTap,
      child: SizedBox(
        width: compact ? null : width,
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.symmetric(
                horizontal: S.s2, vertical: compact ? 8 : S.of(7)),
            child: AnimatedContainer(
              duration: Motion.quick,
              height: compact
                  ? scaledChrome(context, PaneRow.pill)
                  : scaledChrome(context, 32),
              constraints: compact ? BoxConstraints(maxWidth: width) : null,
              padding: EdgeInsets.fromLTRB(
                  compact ? 8 : S.s12, 0, compact ? 4 : S.s8, 0),
              decoration: FillDecoration(
                color: active && !compact
                    ? AppColors.surface2
                    : Colors.transparent,
                borderRadius:
                    BorderRadius.circular(compact ? PaneRow.radius : R.card),
              ),
              child: Row(
                  mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
                  children: [
                    AppIcon(tab.icon,
                        size: 14,
                        color: active ? AppColors.fg1 : AppColors.fg3),
                    SizedBox(width: S.s8),
                    Flexible(
                      fit: compact ? FlexFit.loose : FlexFit.tight,
                      child: Text(
                        tab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(compact ? PaneRow.label : 13,
                            weight: active ? W.label : W.body,
                            color: active ? AppColors.fg1 : PaneRow.labelOff),
                      ),
                    ),
                    if (pinned)
                      SizedBox(width: S.s6)
                    else ...[
                      SizedBox(width: S.s6),
                      TapDetector(
                        onTap: onClose,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: EdgeInsets.all(S.of(3)),
                          child: AppIcon('x', size: 11, color: AppColors.fg3),
                        ),
                      ),
                    ],
                  ]),
            ),
          ),
          if (active && compact)
            Positioned(
              left: 6,
              right: 6,
              bottom: 0,
              height: 2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(1)),
              ),
            ),
        ]),
      ),
    );

    if (pinned) return chip;
    if (kMobile) {
      return LongPressDraggable<RightTab>(
        data: tab,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: ReadoutDragFeedback(tab: tab),
        childWhenDragging: Opacity(opacity: 0.4, child: chip),
        onDragStarted: onDragStarted,
        onDragEnd: onDragEnd,
        child: chip,
      );
    }
    return Draggable<RightTab>(
      data: tab,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: ReadoutDragFeedback(tab: tab),
      childWhenDragging: Opacity(opacity: 0.4, child: chip),
      onDragStarted: onDragStarted,
      onDragEnd: onDragEnd,
      child: chip,
    );
  }
}

/// One docked shell tab chip in a pane strip.
class PaneTabChip extends StatelessWidget {
  final ShellPane pane;
  final ShellTab tab;
  final bool active;
  final double width;
  final String? status;
  final LimitStop? limit;
  final bool canDismiss;
  final VoidCallback onTap;
  final VoidCallback onDismiss;
  final VoidCallback onDragStarted;
  final void Function(DraggableDetails) onDragEnd;

  const PaneTabChip({
    super.key,
    required this.pane,
    required this.tab,
    required this.active,
    required this.width,
    required this.status,
    this.limit,
    required this.canDismiss,
    required this.onTap,
    required this.onDismiss,
    required this.onDragStarted,
    required this.onDragEnd,
    this.compact = false,
  });

  final bool compact;

  /// The window tab already names the session, so its own chip reads "Chat".
  bool get chat => !kMobile && tab.isSessionChat;

  @override
  Widget build(BuildContext context) {
    final chip = TapDetector(
      onTap: onTap,
      child: SizedBox(
        width: compact ? null : width,
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.symmetric(
                horizontal: S.s2, vertical: compact ? 8 : S.of(7)),
            child: AnimatedContainer(
              duration: Motion.quick,
              height: compact
                  ? scaledChrome(context, PaneRow.pill)
                  : scaledChrome(context, 32),
              constraints: compact ? BoxConstraints(maxWidth: width) : null,
              padding: EdgeInsets.fromLTRB(
                  compact ? 8 : S.s12, 0, compact ? 4 : S.s8, 0),
              decoration: FillDecoration(
                color: active && !compact
                    ? AppColors.surface2
                    : Colors.transparent,
                borderRadius:
                    BorderRadius.circular(compact ? PaneRow.radius : R.card),
              ),
              child: Row(
                  mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
                  children: [
                    if (limit case final stop?)
                      Tooltip(
                        message: deskLimitText(stop),
                        child: AppIcon('timer', size: 14, color: AppColors.run),
                      )
                    else
                      SessionStateIcon(
                        status: status,
                        icon: chat ? 'chat' : tabIconKind(tab),
                        size: 14,
                        animate: false,
                      ),
                    SizedBox(width: S.s8),
                    Flexible(
                      fit: compact ? FlexFit.loose : FlexFit.tight,
                      child: Text(
                        chat
                            ? 'Chat'
                            : tab.title.isEmpty
                                ? '(untitled)'
                                : tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(compact ? PaneRow.label : 13,
                            weight: active ? W.label : W.body,
                            color: active ? AppColors.fg1 : PaneRow.labelOff),
                      ),
                    ),
                    if (canDismiss) ...[
                      SizedBox(width: S.s6),
                      TapDetector(
                        onTap: onDismiss,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: EdgeInsets.all(S.of(3)),
                          child: AppIcon('x', size: 11, color: AppColors.fg3),
                        ),
                      ),
                    ],
                  ]),
            ),
          ),
          if (active && compact)
            Positioned(
              left: 6,
              right: 6,
              bottom: 0,
              height: 2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(1)),
              ),
            ),
        ]),
      ),
    );

    if (kMobile) {
      return LongPressDraggable<ShellTab>(
        data: tab,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: TabDragFeedback(tab: tab),
        childWhenDragging: Opacity(opacity: 0.4, child: chip),
        onDragStarted: onDragStarted,
        onDragEnd: onDragEnd,
        child: chip,
      );
    }
    return Draggable<ShellTab>(
      data: tab,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: TabDragFeedback(tab: tab),
      childWhenDragging: Opacity(opacity: 0.4, child: chip),
      onDragStarted: onDragStarted,
      onDragEnd: onDragEnd,
      child: chip,
    );
  }
}

/// The tab strip for a pane, containing both docked ShellTabs and RightTabs.
class PaneStrip extends StatelessWidget {
  final ShellPane pane;
  final List<ShellTab> tabs;
  final List<RightTab> readouts;
  final String? activeKey;
  final String? Function(ShellTab) statusForTab;
  final LimitStop? Function(ShellTab)? limitForTab;
  final bool Function(ShellTab) canDismissTab;
  final void Function(ShellTab) onActivateTab;
  final void Function(ShellTab) onDismissTab;
  final void Function(RightTab) onActivateReadout;
  final void Function(RightTab) onCloseReadout;
  final VoidCallback onDragStarted;
  final void Function(DraggableDetails) onDragEnd;

  /// Sits right after the last chip (the "+" button).
  final Widget? afterTabs;

  /// Pinned at the strip's right end (session actions, panel toggle); gets the
  /// strip's width so it can pick docked or floating.
  final Widget Function(double width)? trailing;

  const PaneStrip({
    super.key,
    required this.pane,
    required this.tabs,
    required this.readouts,
    required this.activeKey,
    required this.statusForTab,
    this.limitForTab,
    required this.canDismissTab,
    required this.onActivateTab,
    required this.onDismissTab,
    required this.onActivateReadout,
    required this.onCloseReadout,
    required this.onDragStarted,
    required this.onDragEnd,
    this.afterTabs,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final count = tabs.length + readouts.length;
    final compact = !kMobile;
    return Container(
      height: compact ? scaledChrome(context, PaneRow.height) : 46,
      // Desktop: a hairline under the tabs, as in the reference.
      decoration: BoxDecoration(
        color: kMobile ? AppColors.pageCanvas : Colors.transparent,
        border: kMobile
            ? null
            : Border(
                bottom: BorderSide(
                    color: AppColors.paneLine, width: AppColors.hairline)),
      ),
      child: LayoutBuilder(builder: (context, outer) {
        final list = _chips(count, compact);
        final tail = trailing;
        if (tail == null) return list;
        // The trailing builder owns its end padding; the docked panel's strip runs to the edge.
        return Row(children: [
          Expanded(child: list),
          tail(outer.maxWidth),
        ]);
      }),
    );
  }

  Widget _chips(int count, bool compact) {
    final extra = afterTabs == null ? 0 : 1;
    return Stack(fit: StackFit.expand, children: [
      LayoutBuilder(builder: (context, c) {
        final fit = kPaneTabWidth(c.maxWidth - 12, count);
        final w = compact && fit > 180 ? 180.0 : fit;
        return ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: S.s6),
          itemCount: count + extra,
          separatorBuilder: (_, __) => const SizedBox.shrink(),
          itemBuilder: (_, i) {
            if (i >= count) return Center(child: afterTabs);
            if (i < tabs.length) {
              final t = tabs[i];
              return PaneTabChip(
                pane: pane,
                tab: t,
                active: t.key == activeKey,
                width: w,
                status: statusForTab(t),
                limit: limitForTab?.call(t),
                canDismiss: canDismissTab(t),
                onTap: () => onActivateTab(t),
                onDismiss: () => onDismissTab(t),
                onDragStarted: onDragStarted,
                onDragEnd: onDragEnd,
                compact: compact,
              );
            }
            final r = readouts[i - tabs.length];
            return ReadoutChip(
              pane: pane,
              tab: r,
              active: r.key == activeKey,
              width: w,
              onTap: () => onActivateReadout(r),
              onClose: () => onCloseReadout(r),
              onDragStarted: onDragStarted,
              onDragEnd: onDragEnd,
              compact: compact,
            );
          },
        );
      }),
    ]);
  }
}

/// Renders the body content of a RightTab (Lanes, Tasks, Checkpoints, Recurring, or Agent detail).
class RightTabBody extends StatelessWidget {
  final RightTab tab;
  final HarnessState? state;
  final MacSessionControls? controls;
  final DaemonClient? client;
  final String? activeSessionId;
  final VoidCallback? onClose;
  final void Function(String path, String name)? onOpenFile;
  final Widget? deskTrailing;
  final VoidCallback? onDeskInfo;
  final ValueChanged<String>? onAgentAction;

  const RightTabBody({
    super.key,
    required this.tab,
    required this.state,
    required this.controls,
    required this.client,
    required this.activeSessionId,
    this.onClose,
    this.onOpenFile,
    this.deskTrailing,
    this.onDeskInfo,
    this.onAgentAction,
  });

  @override
  Widget build(BuildContext context) {
    final request = tab.request;
    if (request != null) {
      return ShellPanelBody(
          key: ValueKey(request.key),
          request: request,
          onClose: onClose ?? () {});
    }
    final tools = tab.tools;
    if (tools != null) {
      final view = ToolBatchView(
        key: ObjectKey(tools),
        batch: tools,
        onClose: onClose ?? () {},
        docked: true,
      );
      final c = client;
      return c == null
          ? view
          : DaemonScope(client: c, onOpenFile: onOpenFile, child: view);
    }
    final agent = tab.agent;
    if (agent != null) {
      final chat = CoordinationAgentDetail(
        agent: agent,
        client: client,
        embedded: true,
        // Desktop: no stage; the thread opens with a scrolling agent head.
        tabHeader: kMobile,
        deskTrailing: deskTrailing,
        onDeskInfo: onDeskInfo,
        onAgentAction: onAgentAction,
      );
      final c = client;
      if (c == null) return chat;
      // Work is the agent's desk session in place: one page, two views.
      return ValueListenableBuilder<Set<String>>(
        valueListenable: agentWorkView,
        builder: (_, work, __) => work.contains(agent.id)
            ? SessionScreen(
                key: ValueKey('agent-work-${agent.id}'),
                client: c,
                sessionId: 'inbox-${agent.id}',
                title: agent.displayName,
                embedded: true,
                onBack: kMobile
                    ? null
                    : () => setAgentWorkView(agent.id, false),
              )
            : chat,
      );
    }
    return const SizedBox.shrink();
  }
}

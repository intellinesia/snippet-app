import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/agent_cluster.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell_models.dart';
import '../tap_detector.dart';

/// Context menu shown when right clicking or long-pressing a tab.
void showTabContextMenu({
  required BuildContext context,
  required ShellTab tab,
  required int index,
  required bool hasNonLeadTabs,
  required VoidCallback onCloseTab,
  required VoidCallback onCloseOthers,
  required VoidCallback onCloseAll,
  Offset? position,
}) {
  if (!kMobile) {
    showAppMenu<String>(
      context,
      point: position ?? const Offset(200, 44),
      below: true,
      items: [
        if (!tab.isLead)
          appMenuItem(
            value: 'close',
            icon: 'x',
            label: 'Close tab',
          ),
        if (hasNonLeadTabs)
          appMenuItem(
            value: 'close_others',
            icon: 'copy',
            label: 'Close other tabs',
          ),
        if (hasNonLeadTabs)
          appMenuItem(
            value: 'close_all',
            icon: 'trash',
            label: 'Close all tabs',
            danger: true,
          ),
      ],
    ).then((choice) {
      if (choice == 'close') onCloseTab();
      if (choice == 'close_others') onCloseOthers();
      if (choice == 'close_all') onCloseAll();
    });
    return;
  }

  showAppMenu<String>(
    context,
    items: [
      appMenuHeading<String>(tab.title.isEmpty ? '(untitled)' : tab.title),
      if (!tab.isLead)
        appMenuItem(value: 'close', icon: 'x', label: 'Close tab'),
      if (hasNonLeadTabs)
        appMenuItem(
            value: 'close_others', icon: 'copy', label: 'Close other tabs'),
      if (hasNonLeadTabs)
        appMenuItem(
            value: 'close_all',
            icon: 'trash',
            label: 'Close all tabs',
            danger: true),
    ],
  ).then((choice) {
    if (choice == 'close') onCloseTab();
    if (choice == 'close_others') onCloseOthers();
    if (choice == 'close_all') onCloseAll();
  });
}

/// A standalone rounded card tab chip used in fallback desktop and mobile layouts.
class CardTabChip extends StatelessWidget {
  final ShellTab tab;
  final bool isActive;
  final String subtitle;
  final bool canClose;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onClose;
  final GlobalKey chipKey;
  final double width;

  const CardTabChip({
    super.key,
    required this.tab,
    required this.isActive,
    required this.subtitle,
    required this.canClose,
    required this.onTap,
    required this.onLongPress,
    required this.onClose,
    required this.chipKey,
    this.width = 220,
  });

  @override
  Widget build(BuildContext context) {
    final title = tab.title.isEmpty ? '(untitled)' : tab.title;
    final desktop = !kMobile;

    if (!desktop) {
      return TapDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: Motion.quick,
          curve: Motion.enter,
          key: chipKey,
          margin: EdgeInsets.symmetric(vertical: S.of(7), horizontal: S.of(3)),
          padding: EdgeInsets.only(left: S.s12, right: S.s6),
          decoration: BoxDecoration(
            color: isActive ? AppColors.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            tabGroupAgentIds(tab) != null
                ? AgentCluster(ids: tabGroupAgentIds(tab)!, size: 16)
                : AppIcon(
                    tabIconKind(tab),
                    size: 14,
                    color: isActive ? AppColors.accent : AppColors.fg4,
                  ),
            SizedBox(width: S.s6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    sans(13, color: isActive ? AppColors.fg1 : AppColors.fg3),
              ),
            ),
            if (canClose) ...[
              SizedBox(width: S.s4),
              TapDetector(
                onTap: onClose,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: EdgeInsets.all(S.s4),
                  child: AppIcon('x', size: 10, color: AppColors.fg4),
                ),
              ),
            ],
          ]),
        ),
      );
    }

    // Desktop card tab: bounded width, distinct card surface, 2-line label
    return TapDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: S.of(3), vertical: S.s4),
        child: SizedBox(
          width: width,
          child: AnimatedContainer(
            duration: Motion.press,
            curve: Motion.enter,
            key: chipKey,
            padding: EdgeInsets.symmetric(horizontal: S.of(10), vertical: S.s4),
            decoration: BoxDecoration(
              color: isActive ? AppColors.tint3 : Colors.transparent,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Row(
              children: [
                tabGroupAgentIds(tab) != null
                    ? AgentCluster(ids: tabGroupAgentIds(tab)!, size: 16)
                    : AppIcon(
                        tabIconKind(tab),
                        size: 14,
                        color: isActive ? AppColors.accent : AppColors.fg4,
                      ),
                SizedBox(width: S.s8),
                Expanded(
                  // A short strip (narrow window) drops the second line.
                  child: LayoutBuilder(
                      builder: (context, box) => Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(
                                  11,
                                  weight: isActive ? W.label : W.body,
                                  color:
                                      isActive ? AppColors.fg1 : AppColors.fg3,
                                ),
                              ),
                              if (box.maxHeight >= 32)
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TS.caption(),
                                ),
                            ],
                          )),
                ),
                if (canClose) ...[
                  SizedBox(width: S.s4),
                  TapDetector(
                    onTap: onClose,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(R.xs),
                      ),
                      child: AppIcon('x',
                          size: 10,
                          color: isActive ? AppColors.fg3 : AppColors.fg4),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Color activeBorderColor(bool isActive) =>
      isActive ? AppColors.border2 : Colors.transparent;
}

/// The horizontal card tab strip with sidebar toggle, cards list, plus button, and file actions.
class CardTabStrip extends StatelessWidget {
  final ScrollController controller;
  final List<ShellTab> tabs;
  final int activeIndex;
  final VoidCallback? onMenu;
  final String Function(ShellTab) subtitleForTab;
  final bool Function(ShellTab) canCloseTab;
  final void Function(int) onActivateTab;
  final void Function(int) onTabMenu;
  final void Function(int) onCloseTab;
  final VoidCallback onNewTab;
  final bool isFileActive;
  final VoidCallback? onDownloadFile;
  final VoidCallback? onEditFile;
  final GlobalKey Function(String key) chipKeyFor;

  const CardTabStrip({
    super.key,
    required this.controller,
    required this.tabs,
    required this.activeIndex,
    this.onMenu,
    required this.subtitleForTab,
    required this.canCloseTab,
    required this.onActivateTab,
    required this.onTabMenu,
    required this.onCloseTab,
    required this.onNewTab,
    this.isFileActive = false,
    this.onDownloadFile,
    this.onEditFile,
    required this.chipKeyFor,
  });

  @override
  Widget build(BuildContext context) {
    final compact = kMobile ? M.tabStripHeight : 42.0;
    return LayoutBuilder(builder: (context, stripBox) {
      final fixed = (onMenu == null ? 0.0 : 36.0) +
          28.0 +
          18.0 +
          (!kMobile && isFileActive ? 64.0 : 0.0);
      final share = stripBox.maxWidth.isFinite && tabs.isNotEmpty
          ? (stripBox.maxWidth - fixed - 6 * tabs.length) / tabs.length
          : 220.0;
      final tabWidth = share.clamp(148.0, 220.0).toDouble();
      return Container(
        height: compact,
        color: AppColors.paneBg,
        child: Row(children: [
        if (onMenu != null)
          IconBtn('sidebar',
              size: kMobile ? M.tabActionSize : 36,
              iconSize: kMobile ? M.tabIconSize : 16,
              tooltip: 'Sidebar',
              onTap: onMenu),
        Expanded(
          child: SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.of(3)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < tabs.length; i++)
                  CardTabChip(
                    tab: tabs[i],
                    isActive: i == activeIndex,
                    subtitle: subtitleForTab(tabs[i]),
                    canClose: canCloseTab(tabs[i]),
                    onTap: () => onActivateTab(i),
                    onLongPress: () {
                      HapticFeedback.selectionClick();
                      onTabMenu(i);
                    },
                    onClose: () => onCloseTab(i),
                    chipKey: chipKeyFor(tabs[i].key),
                    width: tabWidth,
                  ),
                SizedBox(width: S.s4),
                IconBtn(
                  'plus',
                  size: 28,
                  iconSize: 14,
                  tooltip: 'New tab',
                  onTap: onNewTab,
                ),
              ],
            ),
          ),
        ),
        if (!kMobile && isFileActive) ...[
          if (onDownloadFile != null)
            IconBtn('download',
                size: 32,
                iconSize: 14,
                tooltip: 'Download',
                onTap: onDownloadFile),
          if (onEditFile != null)
            IconBtn('edit',
                size: 32, iconSize: 14, tooltip: 'Edit', onTap: onEditFile),
        ],
        ]),
      );
    });
  }
}

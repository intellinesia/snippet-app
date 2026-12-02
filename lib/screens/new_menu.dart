import 'package:flutter/material.dart';

import '../mobile_kit.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

enum _NewAction { session, agent, group, shell, task }

/// Opens the desktop "New" popover below [anchor] and runs the chosen callback.
/// [recentProjects] are folder paths; picking one calls [onNewSessionIn].
Future<void> showNewMenu(
  BuildContext anchor, {
  required VoidCallback onNewSession,
  required VoidCallback onNewAgent,
  required VoidCallback onNewGroup,
  VoidCallback? onNewShell,
  VoidCallback? onNewTask,
  List<String> recentProjects = const [],
  ValueChanged<String>? onNewSessionIn,
}) async {
  Widget key(String text) => Text(text, style: mono(11, color: AppColors.fg4));
  final projects = recentProjects.take(5).toList();
  final picked = await showAppMenu<Object>(
    anchor,
    anchor: anchor,
    below: true,
    minWidth: 330,
    maxWidth: 330,
    items: [
      appMenuRow<Object>(
        value: _NewAction.session,
        icon: 'chat',
        label: 'New session',
        description: 'Pick a project, agent and model',
        trailingWidget: kMobile ? null : key(kMacOS ? '⌘ N' : 'Ctrl N'),
        height: 50,
      ),
      appMenuRow<Object>(
        value: _NewAction.agent,
        icon: 'bot',
        label: 'New agent',
        description: 'A specialist with its own model and memory',
        height: 50,
      ),
      appMenuRow<Object>(
        value: _NewAction.group,
        icon: 'users',
        label: 'New group',
        description: 'Several agents in one conversation',
        height: 50,
      ),
      if (onNewShell != null || onNewTask != null)
        const PopupMenuDivider(height: 9),
      if (onNewShell != null)
        appMenuRow<Object>(
            value: _NewAction.shell, icon: 'terminal', label: 'New shell'),
      if (onNewTask != null)
        appMenuRow<Object>(
            value: _NewAction.task, icon: 'kanban', label: 'New task'),
      if (projects.isNotEmpty && onNewSessionIn != null) ...[
        appMenuHeading<Object>('New session in'),
        for (final p in projects)
          appMenuRow<Object>(
            value: p,
            icon: 'folder',
            label: lastPathSegment(p, ifEmpty: p),
            trailingWidget: key(_parentOf(p)),
          ),
      ],
    ],
  );
  switch (picked) {
    case _NewAction.session:
      onNewSession();
    case _NewAction.agent:
      onNewAgent();
    case _NewAction.group:
      onNewGroup();
    case _NewAction.shell:
      onNewShell?.call();
    case _NewAction.task:
      onNewTask?.call();
    case final String folder:
      onNewSessionIn?.call(folder);
    default:
  }
}

String _parentOf(String path) {
  final i = path.lastIndexOf('/');
  var parent = i > 0 ? path.substring(0, i) : '/';
  parent = parent.replaceFirst(RegExp(r'^/(home|Users)/[^/]+'), '~');
  return parent.isEmpty ? '~' : parent;
}

/// The phone New sheet behind the one create button: session, agent, group
/// and task as one even two-up grid. No shell: a phone has no use for one.
Future<void> showNewSheet(
  BuildContext context, {
  required VoidCallback onNewSession,
  required VoidCallback onNewAgent,
  required VoidCallback onNewGroup,
  VoidCallback? onNewTask,
}) async {
  final rows = <(_NewAction, String, String)>[
    (_NewAction.session, 'chat', 'New session'),
    (_NewAction.agent, 'bot', 'New agent'),
    (_NewAction.group, 'users', 'New group'),
    if (onNewTask != null) (_NewAction.task, 'kanban', 'New task'),
  ];
  final picked = await showMkSheet<_NewAction>(
    context,
    title: 'New',
    builder: (ctx) => _NewSheetBody(rows: rows),
  );
  switch (picked) {
    case _NewAction.session:
      onNewSession();
    case _NewAction.agent:
      onNewAgent();
    case _NewAction.group:
      onNewGroup();
    case _NewAction.task:
      onNewTask?.call();
    default:
  }
}

class _NewSheetBody extends StatelessWidget {
  const _NewSheetBody({required this.rows});
  final List<(_NewAction, String, String)> rows;

  @override
  Widget build(BuildContext context) {
    void pick(_NewAction v) => Navigator.of(context).pop(v);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, c) {
      // Large text stacks every tile's icon above its label, so no action name
      // is cut short; one tile deciding alone would make a ragged grid.
      final tileW = (c.maxWidth - 8) / 2;
      double widest(String l) => (TextPainter(
            text: TextSpan(text: l, style: MkSheetTile.labelStyle),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout())
              .width;
      final stacked =
          rows.any((r) => widest(r.$3) > tileW - MkSheetTile.inlineChrome);
      Widget tile((_NewAction, String, String) r) => MkSheetTile(
          key: ValueKey('new-sheet-${r.$1.name}'),
          icon: r.$2,
          label: r.$3,
          wrap: true,
          stacked: stacked,
          onTap: () => pick(r.$1));
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i += 2)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                // Both tiles in a row take the taller one's height.
                child: IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: tile(rows[i])),
                        const SizedBox(width: 8),
                        Expanded(
                            child: i + 1 < rows.length
                                ? tile(rows[i + 1])
                                : const SizedBox()),
                      ]),
                ),
              ),
          ],
        ),
      );
    });
  }
}

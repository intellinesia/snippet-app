import 'package:flutter/material.dart';

import '../mobile_kit.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../tap_detector.dart';

enum _NewAction { session, agent, group, shell, task }

/// What the phone's create button may offer on a page.
enum NewKind { session, agent, group, task }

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
  Widget key(String text) => Text(text, style: mono(11, color: AppColors.fg3));
  final seen = <String>{};
  final projects = [
    for (final p in recentProjects)
      if (seen.add(newMenuFolder(p))) newMenuFolder(p),
  ].take(5).toList();
  final picked = await showAppMenu<Object>(
    anchor,
    anchor: anchor,
    below: true,
    items: [
      appMenuRow<Object>(
        value: _NewAction.session,
        icon: 'chat',
        label: 'New session',
        trailingWidget: kMobile ? null : key(kMacOS ? '⌘ N' : 'Ctrl N'),
      ),
      appMenuRow<Object>(
        value: _NewAction.agent,
        icon: 'bot',
        label: 'New agent',
      ),
      appMenuRow<Object>(
        value: _NewAction.group,
        icon: 'users',
        label: 'New group',
      ),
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
            // The folder's name always shows; its place gives way.
            trailing: _parentOf(p),
            trailingStyle: mono(11, color: AppColors.fg3),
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

/// [path] without the slashes after its last name, so one folder written
/// two ways is one row.
String newMenuFolder(String path) {
  var p = path.trim();
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

String _parentOf(String path) {
  path = newMenuFolder(path);
  final i = path.lastIndexOf('/');
  var parent = i > 0 ? path.substring(0, i) : '/';
  parent = parent.replaceFirst(RegExp(r'^/(home|Users)/[^/]+'), '~');
  return parent.isEmpty ? '~' : parent;
}

/// The phone New sheet behind the create button. [only] keeps it to what
/// fits the page it opened from; a single choice skips the sheet. No shell:
/// a phone has no use for one.
Future<void> showNewSheet(
  BuildContext context, {
  required VoidCallback onNewSession,
  required VoidCallback onNewAgent,
  required VoidCallback onNewGroup,
  VoidCallback? onNewTask,
  Set<NewKind>? only,
}) async {
  bool keep(NewKind k) => only == null || only.contains(k);
  final rows = <(_NewAction, String, String)>[
    if (keep(NewKind.session)) (_NewAction.session, 'chat', 'New session'),
    if (keep(NewKind.agent)) (_NewAction.agent, 'bot', 'New agent'),
    if (keep(NewKind.group)) (_NewAction.group, 'users', 'New group'),
    if (onNewTask != null && keep(NewKind.task))
      (_NewAction.task, 'kanban', 'New task'),
  ];
  if (rows.isEmpty) return;
  final picked = rows.length == 1
      ? rows.single.$1
      : await showMkSheet<_NewAction>(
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

  static const _lines = {
    _NewAction.session: 'Pick a project, agent and model',
    _NewAction.agent: 'A specialist with its own model and memory',
    _NewAction.group: 'Several agents in one conversation',
    _NewAction.task: 'Hand Lead something to get done',
  };

  @override
  Widget build(BuildContext context) {
    void pick(_NewAction v) => Navigator.of(context).pop(v);
    // One calm list: an icon tile, the name, and one line on what it makes.
    // At very large text the sheet stops at 85% of the screen and scrolls.
    final cap = MediaQuery.sizeOf(context).height * 0.85 - 170;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: cap),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final r in rows)
              _NewRow(
                  key: ValueKey('new-sheet-${r.$1.name}'),
                  icon: r.$2,
                  label: r.$3,
                  line: _lines[r.$1] ?? '',
                  onTap: () => pick(r.$1)),
          ],
        ),
      ),
    );
  }
}

class _NewRow extends StatelessWidget {
  const _NewRow(
      {super.key,
      required this.icon,
      required this.label,
      required this.line,
      required this.onTap});
  final String icon, label, line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(13)),
                  child: Center(
                      child: AppIcon(icon, size: 20, color: AppColors.fg1)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label,
                            style:
                                sans(16.5, height: 1.3, color: AppColors.fg1)),
                        if (line.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(line,
                              style: sans(13.5,
                                  height: 1.35, color: AppColors.fg3)),
                        ],
                      ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// The phone's create button. The shell sets it while it is up; a tab root
/// that names what it can make shows a plus at the end of its bar, and the
/// plus opens the New sheet with just those choices.
final ValueNotifier<void Function(Set<NewKind> only)?> phoneCreate =
    ValueNotifier(null);

class PhoneCreateButton extends StatelessWidget {
  const PhoneCreateButton({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final mark = AppIcon('plus', size: a ? 22 : 20, color: AppColors.fg1);
    return Semantics(
      button: true,
      label: 'New',
      excludeSemantics: true,
      child: TapDetector(
        key: const ValueKey('phone-create'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: a
            // Android: a quiet tonal circle inside the 48 target, so the one
            // way to make something reads apart from the bar's other icons.
            ? SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: AppColors.surface2, shape: BoxShape.circle),
                    child: Center(child: mark),
                  ),
                ),
              )
            // iPhone: its own glass circle beside the grouped capsule.
            : MkGlass(
                radius: 22,
                child:
                    SizedBox(width: 44, height: 44, child: Center(child: mark)),
              ),
      ),
    );
  }
}

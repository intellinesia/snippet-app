import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../desk_tokens.dart';
import '../../models.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_status_row.dart';
import '../../screens/tasks/task_sheet_parts.dart' show taskBrief;

/// Which task row's card shows beside the Tasks list, and when.
///
/// The card waits a moment under the pointer, then follows it from row to
/// row without closing in between, and goes once the pointer leaves the list.
class TaskPeek {
  TaskPeek({
    this.wait = const Duration(milliseconds: 550),
    this.linger = const Duration(milliseconds: 160),
  });

  /// How long a row is pointed at before its card shows.
  final Duration wait;

  /// How long the card stays after the pointer leaves, so moving between
  /// rows never closes it.
  final Duration linger;

  /// The task whose card shows, if any.
  final shown = ValueNotifier<String?>(null);

  /// The row under the pointer, or focused from the keyboard.
  String? _at;
  Timer? _show, _hide;

  /// A row is pointed at, or reached from the keyboard.
  void enter(String id) {
    _hide?.cancel();
    _at = id;
    if (shown.value != null) {
      // Already showing: move straight to this row.
      _show?.cancel();
      shown.value = id;
      return;
    }
    _show?.cancel();
    _show = Timer(wait, () {
      if (_at == id) shown.value = id;
    });
  }

  /// The pointer or focus left [id]'s row.
  void leave(String id) {
    if (_at != id) return;
    _at = null;
    _show?.cancel();
    _hide?.cancel();
    _hide = Timer(linger, () {
      if (_at == null) shown.value = null;
    });
  }

  /// A press, a scroll or Escape: the card goes at once.
  void close() {
    _show?.cancel();
    _hide?.cancel();
    _at = null;
    shown.value = null;
  }

  void dispose() {
    _show?.cancel();
    _hide?.cancel();
    shown.dispose();
  }
}

/// Places the card to the right of the list, its top level with the row's,
/// moved up where it would run off the bottom.
class TaskPeekPlace extends SingleChildLayoutDelegate {
  TaskPeekPlace({required this.list, required this.row});

  /// The list's box and the row's, in the overlay.
  final Rect list, row;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) =>
      BoxConstraints(maxWidth: 320, maxHeight: math.max(0, box.maxHeight - 16));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = math.min(list.right + 8, size.width - child.width - 8);
    final double y = (row.top - 4)
        .clamp(8.0, math.max(8.0, size.height - child.height - 8))
        .toDouble();
    return Offset(math.max(8.0, x), y);
  }

  @override
  bool shouldRelayout(TaskPeekPlace old) => old.list != list || old.row != row;
}

/// How many steps show before the rest fold into a count.
const _ahead = 2;

/// A task's card beside the list: its title, a few lines of summary, and
/// where its steps stand (the done ones folded, the current one marked, then
/// the next few). With no steps it shows the summary alone.
class TaskPeekCard extends StatelessWidget {
  const TaskPeekCard({super.key, required this.task, this.full});

  /// The row's task, from the list.
  final TaskItem task;

  /// The same task in full, with its steps, once it has loaded.
  final TaskItem? full;

  @override
  Widget build(BuildContext context) {
    final t = full ?? task;
    final summary = _summary(t);
    final steps =
        full?.checklist.current.toList() ?? const <TaskChecklistItem>[];
    return Container(
      key: const ValueKey('task-peek'),
      width: 300,
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      decoration: BoxDecoration(
        color: Desk.tipFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Desk.tipEdge),
        boxShadow: Desk.readerShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(13.5, height: 19 / 13.5, color: Desk.onSelected)
                  .copyWith(fontWeight: FontWeight.w500)),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(summary,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(12.5, height: 18 / 12.5, color: Desk.tipSecond)),
          ],
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 8),
            ..._steps(steps),
          ],
        ],
      ),
    );
  }

  static String _summary(TaskItem t) {
    final about = taskBrief(t);
    if (about.isNotEmpty) {
      return about
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'^[#>*\-\s]+'), '').trim())
          .where((l) => l.isNotEmpty)
          .join(' ');
    }
    return t.currentStep ?? '';
  }

  List<Widget> _steps(List<TaskChecklistItem> steps) {
    final done = steps.where((s) => s.status == ChecklistStatus.done).length;
    if (done == steps.length) {
      return [
        _Step(
            glyph: DeskGlyph.done,
            text: steps.length == 1
                ? 'The one step is done'
                : 'All ${steps.length} steps done',
            quiet: true),
      ];
    }
    // The step under way, else the first one not done.
    final at = steps.indexWhere((s) =>
        s.status == ChecklistStatus.inProgress ||
        s.status == ChecklistStatus.blocked);
    final from = at >= 0
        ? at
        : steps.indexWhere((s) => s.status != ChecklistStatus.done);
    final before = steps.take(from).length;
    final shown = steps.skip(from).take(1 + _ahead).toList();
    final after = steps.length - from - shown.length;
    return [
      if (before > 0)
        _Step(
            glyph: DeskGlyph.done,
            text: before == 1 ? '1 earlier step' : '$before earlier steps',
            quiet: true),
      for (final (i, s) in shown.indexed)
        _Step(
          glyph: switch (s.status) {
            ChecklistStatus.done => DeskGlyph.done,
            ChecklistStatus.blocked => DeskGlyph.blocked,
            ChecklistStatus.inProgress => DeskGlyph.working,
            _ => DeskGlyph.todo,
          },
          text: s.text,
          current: i == 0 && at >= 0,
        ),
      if (after > 0)
        _Step(
            more: true,
            text: after == 1 ? '1 more step' : '$after more steps',
            quiet: true),
    ];
  }
}

class _Step extends StatelessWidget {
  const _Step(
      {this.glyph,
      required this.text,
      this.current = false,
      this.quiet = false,
      this.more = false});
  final DeskGlyph? glyph;
  final String text;
  final bool current;
  final bool quiet;
  final bool more;

  @override
  Widget build(BuildContext context) {
    final ink = current ? Desk.onSelected : Desk.tipSecond;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 16,
          height: 18,
          child: Center(
            child: more
                ? AppIcon('more', size: 13, color: Desk.tipSecond)
                : glyph == DeskGlyph.done && quiet
                    ? AppIcon('check', size: 13, color: Desk.tipSecond)
                    : DeskStatusGlyph(glyph!,
                        size: 13,
                        color: current
                            ? DeskStatusInk.of(glyph!)
                            : Desk.tipSecond),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(12.5, height: 18 / 12.5, color: ink)
                  .copyWith(fontWeight: current ? FontWeight.w500 : null)),
        ),
      ]),
    );
  }
}

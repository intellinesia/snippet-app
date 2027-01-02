import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../chat/brief_disclosure.dart' show QuietPillButton;
import '../../desk/desk_status_row.dart' show DeskStatusInk;
import '../../models.dart';
import '../../plain_error.dart';
import '../../platform.dart';
import '../../swr.dart';
import '../../theme.dart';
import 'task_sheet_parts.dart' show taskWhen;

/// Subscribe before the initial detail GET so a desk edit during screen load
/// is not lost. A frame invalidates this task; it never supplies item state.
class TaskDetailUpdates {
  TaskDetailUpdates(this.client, this.taskId, this.onChanged) {
    _live = Revalidator(
      client: client,
      on: (frame) {
        if (frame['kind'] != 'coordination_event') return false;
        final event = frame['event'];
        if (event is! Map ||
            !const {
              'task.checklist_updated',
              'task.progress',
              'task.state_updated',
              'task.updated',
              'task.reported',
              'task.in_review',
              'task.report_superseded',
              'task.review_findings',
              'task.verdict',
            }.contains(event['event_type'])) {
          return false;
        }
        final payload = event['payload'];
        return payload is Map && payload['task_id'] == taskId;
      },
      onRevalidate: ({required bool force}) => unawaited(refresh()),
    );
  }

  final DaemonClient client;
  final String taskId;
  final ValueChanged<TaskItem> onChanged;
  late final Revalidator _live;
  bool _disposed = false;
  int _requested = 0;
  int _applied = 0;
  TaskItem? latest;

  Future<TaskItem> read() async {
    final request = ++_requested;
    final task = await client.getTask(taskId);
    if (request > _applied) {
      _applied = request;
      latest = task;
    }
    return latest!;
  }

  /// A tracked task can only be approved through the explicit review route.
  /// Generic status responses may omit the full checklist: re-read the task.
  Future<TaskItem> setStatus(TaskItem before, TaskStatus to,
      {String? finding}) async {
    if (!before.hasChecklist) return client.setTaskStatus(taskId, to);
    final TaskStatus confirmed;
    if (to == TaskStatus.done) {
      final hold = before.checklistCompletionHold;
      if (hold != null) throw SaidError(hold);
      confirmed = await _verdict(before, 'approve', const []);
    } else if (finding != null) {
      confirmed = await _verdict(before, 'changes', [finding]);
    } else {
      confirmed = (await client.setTaskStatus(taskId, to)).status;
    }
    try {
      return await read();
    } catch (_) {
      // The mutation succeeded. Don't turn a failed follow-up GET into a
      // misleading retry; keep the last known contract until reconnect.
      return (latest ?? before).movedTo(confirmed);
    }
  }

  Future<TaskStatus> _verdict(
      TaskItem seen, String verdict, List<String> findings) async {
    try {
      return await client.submitTaskVerdict(
          taskId, verdict, findings, seen.checklist.revision);
    } on TaskVerdictConflict {
      await refresh(); // Show the changed contract; never automatically re-submit.
      rethrow;
    }
  }

  Future<void> refresh() async {
    try {
      final t = await read();
      if (!_disposed) onChanged(t);
    } catch (_) {
      // Keep the last good detail on a transient disconnect. Revalidator
      // fetches again on reconnect and resume.
    }
  }

  void dispose() {
    _disposed = true;
    _live.dispose();
  }
}

/// The steps as a timeline, the same on the phone and the desktop: one line
/// down the side in the order they were written, each step with its state on
/// it and the one under way standing out. A read-only view, never an
/// alternative way to check off session work.
class TaskChecklistSection extends StatefulWidget {
  const TaskChecklistSection(this.task, {this.compact = false, super.key});

  /// In a chat card: a long list shows its first steps until asked for more.
  final bool compact;
  final TaskItem task;

  @override
  State<TaskChecklistSection> createState() => _TaskChecklistSectionState();
}

class _TaskChecklistSectionState extends State<TaskChecklistSection> {
  bool _history = false;
  bool _showAll = false;

  double get _textSize => kMobile ? 15 : 14;
  double get _small => kMobile ? 13 : 12.5;

  @override
  Widget build(BuildContext context) {
    final contract = widget.task.checklist;
    if (contract.items.isEmpty) return const SizedBox.shrink();
    final current = contract.current.toList();
    final removed = contract.items.where((i) => i.removed).toList();
    final count = current.isEmpty
        ? 'No remaining items'
        : '${contract.doneCount} of ${current.length} done';
    final folded = widget.compact && current.length > 3;
    final visible = folded && !_showAll ? current.sublist(0, 2) : current;
    final hold = widget.task.status == TaskStatus.inReview ||
            (current.isNotEmpty && contract.doneCount == current.length)
        ? widget.task.checklistCompletionHold
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Wrap(
              spacing: 10,
              runSpacing: 3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Checklist',
                    style: sans(kMobile ? 15 : 14,
                        weight: W.label, color: AppColors.fg1)),
                Text(count,
                    style: sans(kMobile ? 14 : 12.5, color: AppColors.fg2)),
              ],
            ),
          ),
          if (hold != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(hold,
                  style: sans(kMobile ? 14 : 12.5, color: AppColors.fg2)),
            ),
          const SizedBox(height: 10),
          for (final (i, item) in visible.indexed)
            _step(item,
                before: i == 0 ? null : visible[i - 1],
                last: i == visible.length - 1),
          if (folded)
            Semantics(
              expanded: _showAll,
              child: QuietPillButton(
                wrapLabel: true,
                icon: _showAll ? 'chevron-up' : 'chevron-down',
                label: _showAll
                    ? 'Show fewer items'
                    : 'Show all ${current.length} items',
                onTap: () => setState(() => _showAll = !_showAll),
              ),
            ),
          if (removed.isNotEmpty)
            Semantics(
              expanded: _history,
              child: QuietPillButton(
                wrapLabel: true,
                icon: _history ? 'chevron-up' : 'chevron-down',
                label: _history
                    ? 'Hide removed items'
                    : 'Show ${removed.length} removed ${removed.length == 1 ? 'item' : 'items'}',
                onTap: () => setState(() => _history = !_history),
              ),
            ),
          if (_history)
            for (final (i, item) in removed.indexed)
              _step(item,
                  before: i == 0 ? null : removed[i - 1],
                  last: i == removed.length - 1),
        ],
      ),
    );
  }

  Widget _step(TaskChecklistItem item,
      {required TaskChecklistItem? before, required bool last}) {
    final mark = _StepMark.of(item);
    final started = !item.removed &&
        item.status != ChecklistStatus.pending &&
        item.status != ChecklistStatus.unknown;
    final when =
        started && item.updatedAt != null ? taskWhen(item.updatedAt!) : '';
    final now = mark == _StepMark.working || mark == _StepMark.blocked;
    final done = mark == _StepMark.done;
    final line = MediaQuery.textScalerOf(context).scale(_textSize) * 1.4;
    return MergeSemantics(
      key: ValueKey(item.id),
      child: CustomPaint(
        painter: _StepPainter(mark,
            centre: line / 2,
            up: before == null
                ? null
                : _StepMark.of(before) == _StepMark.done && (done || now),
            down: last ? null : done),
        child: Padding(
          padding: EdgeInsets.only(left: 30, bottom: last ? 4 : 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(item.text,
                style: sans(_textSize,
                    height: 1.4,
                    weight: now ? W.title : null,
                    color: now || done ? AppColors.fg1 : AppColors.fg2)),
            const SizedBox(height: 1),
            Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: item.removed ? 'Removed' : item.status.label,
                    style: now ? TextStyle(color: mark.ink) : null),
                if (when.isNotEmpty) TextSpan(text: '  \u00b7  $when'),
              ]),
              style: sans(_small, height: 1.4, color: AppColors.fg3),
            ),
            if (item.note case final note?)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(note,
                    style: sans(kMobile ? 14 : 13,
                        height: 1.45, color: AppColors.fg2)),
              ),
          ]),
        ),
      ),
    );
  }
}

enum _StepMark {
  todo,
  working,
  blocked,
  done,
  removed;

  static _StepMark of(TaskChecklistItem i) => i.removed
      ? removed
      : switch (i.status) {
          ChecklistStatus.pending || ChecklistStatus.unknown => todo,
          ChecklistStatus.inProgress => working,
          ChecklistStatus.blocked => blocked,
          ChecklistStatus.done => done,
        };

  Color get ink => switch (this) {
        todo || removed => AppColors.fg3,
        working => DeskStatusInk.working,
        blocked => DeskStatusInk.blocked,
        done => DeskStatusInk.done,
      };
}

/// A step's mark and its share of the line. [up] and [down] are null where
/// the line ends, and true where the work has already passed.
class _StepPainter extends CustomPainter {
  _StepPainter(this.mark, {required this.centre, this.up, this.down})
      : ink = mark.ink,
        rest = AppColors.fg3.withValues(alpha: 0.35),
        ground = AppColors.surface1;
  final _StepMark mark;
  final double centre;
  final bool? up, down;
  final Color ink, rest, ground;

  static const _x = 9.0, _r = 7.0, _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(_x, centre);
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    void run(bool? passed, double from, double to) {
      if (passed == null || to <= from) return;
      canvas.drawLine(
          Offset(_x, from),
          Offset(_x, to),
          stroke(passed ? DeskStatusInk.done.withValues(alpha: 0.55) : rest, 1.5)
            ..strokeCap = StrokeCap.butt);
    }

    run(up, 0, centre - _r - _gap);
    run(down, centre + _r + _gap, size.height);
    switch (mark) {
      case _StepMark.todo:
        canvas.drawCircle(c, _r - 1, stroke(ink, 1.5));
      case _StepMark.working:
        canvas.drawCircle(c, _r - 1, stroke(ink, 1.5));
        canvas.drawCircle(c, 3, Paint()..color = ink);
      case _StepMark.done:
        canvas.drawCircle(c, _r, Paint()..color = ink);
        canvas.drawPath(
            Path()
              ..moveTo(c.dx - 3, c.dy + 0.2)
              ..lineTo(c.dx - 0.8, c.dy + 2.4)
              ..lineTo(c.dx + 3.1, c.dy - 2.2),
            stroke(ground, 1.6));
      case _StepMark.blocked:
        canvas.drawCircle(c, _r, Paint()..color = ink);
        canvas.drawLine(c - const Offset(0, 3.2), c + const Offset(0, 0.6),
            stroke(ground, 1.7));
        canvas.drawCircle(
            c + const Offset(0, 3.4), 1, Paint()..color = ground);
      case _StepMark.removed:
        canvas.drawCircle(c, _r - 1, stroke(ink, 1.5));
        canvas.drawLine(
            c - const Offset(2.6, 0), c + const Offset(2.6, 0), stroke(ink, 1.5));
    }
  }

  @override
  bool shouldRepaint(_StepPainter old) =>
      old.mark != mark ||
      old.centre != centre ||
      old.up != up ||
      old.down != down ||
      old.ink != ink ||
      old.ground != ground;
}

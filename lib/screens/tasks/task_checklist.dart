import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../chat/brief_disclosure.dart' show QuietPillButton;
import '../../models.dart';
import '../../plain_error.dart';
import '../../platform.dart';
import '../../swr.dart';
import '../../theme.dart';
import '../../widgets.dart' show AppIcon;
import 'task_rows.dart' show TaskStatusIcon;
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

/// A read-only view, never an alternative way to check off session work.
class TaskChecklistSection extends StatefulWidget {
  const TaskChecklistSection(this.task,
      {this.compact = false, this.foldEarlier = false, super.key});
  final bool compact;

  /// Folds the finished steps before the first open one into one
  /// "N earlier steps" row (the desktop task page).
  final bool foldEarlier;
  final TaskItem task;

  @override
  State<TaskChecklistSection> createState() => _TaskChecklistSectionState();
}

class _TaskChecklistSectionState extends State<TaskChecklistSection> {
  bool _history = false;
  bool _showAll = false;
  bool _earlier = false;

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
    var visible = folded && !_showAll ? current.take(2) : current;
    var lead = 0;
    if (widget.foldEarlier) {
      while (lead < current.length &&
          current[lead].status == ChecklistStatus.done) {
        lead++;
      }
      // Fold only when it saves room; an all-done list keeps its last step.
      if (lead == current.length) lead -= 1;
      if (lead < 2) lead = 0;
      if (lead > 0 && !_earlier) visible = current.skip(lead);
    }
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
          const SizedBox(height: 6),
          if (lead > 0) _earlierRow(lead),
          for (final item in visible) _row(item),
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
            for (final item in removed) _row(item),
        ],
      ),
    );
  }

  Widget _earlierRow(int n) => Semantics(
        button: true,
        expanded: _earlier,
        child: InkWell(
          key: const ValueKey('checklist-earlier'),
          borderRadius: BorderRadius.circular(R.of(6)),
          onTap: () => setState(() => _earlier = !_earlier),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              SizedBox(
                width: 14,
                child: AnimatedRotation(
                  turns: _earlier ? 0.25 : 0,
                  duration: Motion.quick,
                  child:
                      AppIcon('chevron-right', size: 12, color: AppColors.fg3),
                ),
              ),
              const SizedBox(width: 10),
              Text(_earlier ? 'Hide earlier steps' : '$n earlier steps',
                  style: sans(13.5, color: AppColors.fg2)),
            ]),
          ),
        ),
      );

  Widget _row(TaskChecklistItem item) {
    final mark = item.removed
        ? TaskStatus.cancelled
        : switch (item.status) {
            ChecklistStatus.pending ||
            ChecklistStatus.unknown =>
              TaskStatus.todo,
            ChecklistStatus.inProgress => TaskStatus.inProgress,
            ChecklistStatus.blocked => TaskStatus.blocked,
            ChecklistStatus.done => TaskStatus.done,
          };
    final when = item.updatedAt == null ? '' : taskWhen(item.updatedAt!);
    return MergeSemantics(
      key: ValueKey(item.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ExcludeSemantics(child: TaskStatusIcon(mark, size: 14)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.text,
                  style: sans(kMobile ? 15 : 14, color: AppColors.fg1)),
              Text(
                  [
                    item.removed ? 'Removed' : item.status.label,
                    if (when.isNotEmpty) 'Updated $when',
                  ].join(' · '),
                  style: sans(kMobile ? 13 : 12, color: AppColors.fg2)),
              if (item.note case final note?)
                Text(note,
                    style: sans(kMobile ? 14 : 13, color: AppColors.fg2)),
            ]),
          ),
        ]),
      ),
    );
  }
}

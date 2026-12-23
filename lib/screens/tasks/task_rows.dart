import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../menu_widgets.dart' show appMenuItem, showAppMenu;
import '../../mochi.dart';
import '../../models.dart';
import '../../platform.dart';
import '../../tap_detector.dart';
import '../../theme.dart';
import 'task_common.dart';

/// Hairline for the tasks screens: one quiet 1px line, never a heavy outline.
Color get taskHairline => AppColors.fg1.withValues(alpha: 0.07);

/// Status as a 14pt mark: dashed ring (to do), half fill (in progress), ring
/// with a dot (review), dash (blocked), check (done), cross (failed).
class TaskStatusIcon extends StatelessWidget {
  const TaskStatusIcon(this.status, {super.key, this.size = 14});
  final TaskStatus status;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
            painter: _StatusPainter(status, statusMarkColor(status))),
      );
}

Color statusMarkColor(TaskStatus s) => !kMobile
    // Desktop reserves amber for the blocked/needs-you dot alone; every other
    // mark is neutral and the adjacent word carries the state.
    ? (s == TaskStatus.blocked ? AppColors.run : statusColor(s))
    : switch (s) {
        TaskStatus.todo => AppColors.fg3,
        TaskStatus.inProgress => const Color(0xFFE5B13A),
        TaskStatus.inReview => AppColors.accent,
        TaskStatus.blocked => AppColors.danger,
        TaskStatus.done => AppColors.ok,
        TaskStatus.failed => AppColors.danger,
        TaskStatus.cancelled => AppColors.fg3,
      };

class _StatusPainter extends CustomPainter {
  _StatusPainter(this.status, this.color);
  final TaskStatus status;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final fill = Paint()..color = color;
    switch (status) {
      case TaskStatus.todo:
        const n = 8;
        for (var i = 0; i < n; i++) {
          final a = 2 * math.pi * i / n;
          canvas.drawArc(Rect.fromCircle(center: c, radius: r), a, math.pi / n,
              false, stroke);
        }
      case TaskStatus.inProgress:
        canvas.drawCircle(c, r, stroke);
        canvas.drawArc(Rect.fromCircle(center: c, radius: r - 2.5),
            -math.pi / 2, math.pi, true, fill);
      case TaskStatus.inReview:
        canvas.drawCircle(c, r, stroke);
        canvas.drawCircle(c, 2, fill);
      case TaskStatus.blocked:
        if (!kMobile) {
          canvas.drawCircle(c, 3, fill);
        } else {
          canvas.drawCircle(c, r, stroke);
          canvas.drawLine(
              c - const Offset(3, 0), c + const Offset(3, 0), stroke);
        }
      case TaskStatus.done:
        canvas.drawCircle(c, r + 0.5, fill);
        final tick = Paint()
          ..color = AppColors.bg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round;
        final p = Path()
          ..moveTo(c.dx - 3, c.dy)
          ..lineTo(c.dx - 0.8, c.dy + 2.3)
          ..lineTo(c.dx + 3, c.dy - 2.2);
        canvas.drawPath(p, tick);
      case TaskStatus.failed:
      case TaskStatus.cancelled:
        canvas.drawCircle(c, r, stroke);
        canvas.drawLine(
            c - const Offset(2.5, 2.5), c + const Offset(2.5, 2.5), stroke);
        canvas.drawLine(
            c - const Offset(2.5, -2.5), c + const Offset(2.5, -2.5), stroke);
    }
  }

  @override
  bool shouldRepaint(_StatusPainter old) =>
      old.status != status || old.color != color;
}

/// Left inset of a row's content from the list edge: 6 margin plus 8 padding.
const double kTaskRowInset = 14;

/// Where a dense row's title starts: inset, status mark column and gap,
/// shared so the fold and "Load more" text line up with titles.
const double kTaskTitleLeft = kTaskRowInset + 24 + 4;

/// A status group's heading: mark, label, count.
class TaskGroupHeader extends StatelessWidget {
  const TaskGroupHeader(this.status, this.count,
      {super.key, this.first = false});
  final TaskStatus status;
  final int count;
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
        // Same 24pt mark column and left edge as DenseTaskRow, so the heading
        // mark and the row marks share one centre line.
        padding: EdgeInsets.fromLTRB(kTaskRowInset, first ? 8 : 18, 14, 6),
        child: Row(children: [
          SizedBox(width: 24, child: Center(child: TaskStatusIcon(status))),
          const SizedBox(width: 4),
          Text(status.label,
              style: sans(12.5, weight: W.label, color: AppColors.fg2)),
          const SizedBox(width: 8),
          Text('$count', style: sans(12, color: AppColors.fg3)),
        ]),
      );
}

/// The dense desktop row: status, id, title, assignee and age on
/// one 32pt line. Selection and hover are fills, not outlines.
class DenseTaskRow extends StatefulWidget {
  const DenseTaskRow({
    super.key,
    required this.task,
    required this.onTap,
    this.selected = false,
    this.checked = false,
    this.onStatus,
  });
  final TaskItem task;
  final bool selected;
  final bool checked;
  final VoidCallback onTap;

  /// Opens the quick status menu from the status mark.
  final void Function(BuildContext anchor)? onStatus;

  @override
  State<DenseTaskRow> createState() => _DenseTaskRowState();
}

class _DenseTaskRowState extends State<DenseTaskRow> {
  bool _hover = false;

  /// Right-click: open the task, change its status or copy its id.
  Future<void> _menu(Offset point, String id) async {
    final pick = await showAppMenu<String>(context,
        point: point,
        minWidth: 200,
        items: [
          appMenuItem(value: 'open', icon: 'right', label: 'Open'),
          if (widget.onStatus != null)
            appMenuItem(value: 'status', icon: 'check', label: 'Change status'),
          appMenuItem(value: 'copy', icon: 'copy', label: 'Copy ID $id'),
        ]);
    if (!mounted) return;
    switch (pick) {
      case 'open':
        widget.onTap();
      case 'status':
        widget.onStatus!(context);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: widget.task.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final finished =
        const {TaskStatus.done, TaskStatus.cancelled}.contains(t.status);
    final num = RegExp(r'^t-?(\d+)$', caseSensitive: false).firstMatch(t.id);
    final id = num != null
        ? 'T-${num.group(1)}'
        : (t.id.length > 8 ? t.id.substring(0, 8) : t.id).toUpperCase();
    final agent = t.createdByKind == 'agent' ? t.createdById : '';
    final age = taskAge(t);
    final fill = widget.selected || widget.checked
        ? PaneRow.plate
        : _hover
            ? AppColors.hoverPlate
            : Colors.transparent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => _menu(d.globalPosition, id),
        child: Container(
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
              color: fill,
              borderRadius:
                  BorderRadius.circular(kMobile ? R.md : PaneRow.radius)),
          child: Row(children: [
            Builder(
              builder: (anchor) => TapDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onStatus == null
                    ? widget.onTap
                    : () => widget.onStatus!(anchor),
                child: SizedBox(
                    width: kMobile ? 24 : 28,
                    height: 32,
                    child: Center(child: TaskStatusIcon(t.status))),
              ),
            ),
            SizedBox(width: kMobile ? 4 : 0),
            Expanded(
              child: Text(t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13,
                      weight: widget.selected ? W.label : W.body,
                      color: finished ? AppColors.fg3 : taskTitleInk)),
            ),
            if (t.checklistTotal > 0)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: Text('${t.checklistDone}/${t.checklistTotal}',
                    semanticsLabel: '${t.checklistDone} of ${t.checklistTotal} checklist items done',
                    style: sans(12, color: AppColors.fg2)),
              ),
            // The id is reference, not reading: it shows at the end, on
            // hover or when the row is open.
            if (_hover || widget.selected) ...[
              const SizedBox(width: 10),
              Text(id,
                  maxLines: 1,
                  softWrap: false,
                  style: mono(11, color: AppColors.fgDisabled)),
            ],
            if (agent.isNotEmpty) ...[
              const SizedBox(width: 10),
              AgentMochi(agent, size: rowAvatarSize(32)),
            ],
            const SizedBox(width: 10),
            SizedBox(
                width: 28,
                child: Text(age,
                    textAlign: TextAlign.right,
                    style: sans(12, color: AppColors.fg3))),
          ]),
        ),
      ),
    );
  }
}


/// Loading stand-in for the desktop task list: quiet grey rows in the shape
/// of real ones, so the page doesn't flash empty and then jump.
class TaskListSkeleton extends StatefulWidget {
  const TaskListSkeleton({super.key, this.rows = 8});
  final int rows;

  @override
  State<TaskListSkeleton> createState() => _TaskListSkeletonState();
}

class _TaskListSkeletonState extends State<TaskListSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const widths = [0.62, 0.48, 0.71, 0.4, 0.56, 0.66, 0.44, 0.52];
    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(h / 2)),
        );
    final still = reduceMotion(context);
    return Semantics(
      label: 'Loading tasks',
      child: ExcludeSemantics(
        child: FadeTransition(
          opacity: still
              ? const AlwaysStoppedAnimation(0.8)
              : Tween(begin: 0.55, end: 1.0).animate(
                  CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
          child: LayoutBuilder(builder: (_, box) {
            final w = box.maxWidth - kTaskTitleLeft - 60;
            return ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 10),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(kTaskRowInset, 6, 0, 10),
                  child: bar(72, 9),
                ),
                for (var i = 0; i < widget.rows; i++)
                  SizedBox(
                    height: 32,
                    child: Row(children: [
                      const SizedBox(width: kTaskRowInset + 5),
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                            color: AppColors.surface2, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 9),
                      bar(math.max(40, w * widths[i % widths.length]), 9),
                      const Spacer(),
                      bar(22, 9),
                      const SizedBox(width: 14),
                    ]),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

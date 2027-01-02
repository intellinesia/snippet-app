import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chat/message_items.dart' show visibleMessageWords;
import '../../clock.dart';
import '../../mobile_kit.dart';
import '../../models.dart';
import '../../platform.dart';
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../widgets.dart';

/// Pieces of the calm task page shared by phone and desktop: a section
/// label, a status row, the wavy rule, plain update lines and resource rows.

double get _big => kMobile ? 16 : 14;
double get _small => kMobile ? 14 : 12.5;

final _reported = RegExp(r'^Task reported (done|blocked|failed): ');
final _leadingId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\s*[—:-]?\s*',
    caseSensitive: false);

final _sentBack = RegExp(r'^\S+ sent the work back \(round \d+\):\s*');

/// An update's words: what it says first, not what the service puts before it.
String taskPostText(String body) => body
    .trim()
    .replaceFirst(_reported, '')
    .replaceFirst(_sentBack, 'Sent back: ')
    .trim();

/// An update as a sentence: no raw ids, first letter up.
String taskUpdateText(BoardEntry e) {
  var text = taskPostText(e.summary);
  final id = e.correlationId;
  if (id != null && id.isNotEmpty && text.startsWith(id)) {
    text = text.substring(id.length).replaceFirst(RegExp(r'^\s*[—:-]\s*'), '');
  }
  text = text.replaceFirst(_leadingId, '').trim();
  if (text.isEmpty) {
    text = switch (e.kind) {
      'dispatched' => 'Started on the task',
      'reported' => 'Sent a report',
      _ => e.kind.isEmpty ? '' : e.kind[0].toUpperCase() + e.kind.substring(1),
    };
  }
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// "6:48 pm" today, "Mon, 3:30 am" this week, "Dec 1, 3:30 am" before.
String taskWhen(String iso, {DateTime? now}) {
  final at = DateTime.tryParse(iso)?.toLocal();
  if (at == null) return '';
  final today = now ?? DateTime.now();
  final clock = wallClock(at);
  final d0 = DateTime(today.year, today.month, today.day);
  final d1 = DateTime(at.year, at.month, at.day);
  final days = d0.difference(d1).inDays;
  if (days == 0) return clock;
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const mo = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  if (days > 0 && days < 7) return '${wd[at.weekday - 1]}, $clock';
  return '${mo[at.month - 1]} ${at.day}, $clock';
}

final _tier =
    RegExp(r'^tier\s*:\s*[a-z]+[.,]?[ \t]*\n*', caseSensitive: false);
final _forTheAgent =
    RegExp(r'^#{1,6}[ \t]+for the agent[ \t]*$', caseSensitive: false, multiLine: true);

/// The task's brief in two parts: what it is for and, in an older one, the
/// detail it kept for the agent under its own heading. The tier on the first
/// line picks a model; it says nothing about the task.
(String, String) _briefParts(TaskItem t) {
  final said = t.briefWords ?? t.description;
  final words = (said.trim().isNotEmpty ? said : t.plan).trimLeft();
  final text = words.replaceFirst(_tier, '').trim();
  final at = _forTheAgent.firstMatch(text);
  if (at == null) return (text, '');
  return (text.substring(0, at.start).trim(), text.substring(at.end).trim());
}

/// The brief as it is shown in full, its links to attached notes included.
String taskBriefBody(TaskItem t) => _briefParts(t).$1;

/// The brief as plain words.
String taskBrief(TaskItem t) => visibleMessageWords(taskBriefBody(t));
String taskForTheAgent(TaskItem t) => _briefParts(t).$2;

/// A report in two parts: what it tells the reader, and how it was checked.
(String, String) taskReportParts(String body) {
  final at = RegExp(r'\n\n(?=(?:Scope|Checked): )').firstMatch(body);
  return at == null
      ? (body, '')
      : (body.substring(0, at.start).trim(), body.substring(at.end).trim());
}

/// Words that stay closed until asked for, under one quiet line.
class TaskFold extends StatefulWidget {
  const TaskFold(this.label, {super.key, required this.child});
  final String label;
  final Widget child;
  @override
  State<TaskFold> createState() => _TaskFoldState();
}

class _TaskFoldState extends State<TaskFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: kMobile ? 44 : 28),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(widget.label,
                        style: sans(_small, color: AppColors.fg3)),
                  ),
                  const SizedBox(width: 4),
                  AppIcon(_open ? 'chevron-up' : 'chevron-down',
                      size: 12, color: AppColors.fg3),
                ]),
              ),
            ),
          ),
          if (_open) widget.child,
        ],
      );
}

class TaskSheetLabel extends StatelessWidget {
  const TaskSheetLabel(this.text, {super.key, this.top = 28});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top, bottom: 10),
        child: Semantics(
          header: true,
          child: Text(text, style: sans(kMobile ? 14.5 : 13.5, color: AppColors.fg1)),
        ),
      );
}

/// A status line with its mark on the left and an optional quiet line under.
class TaskStatusLine extends StatelessWidget {
  const TaskStatusLine(
      {super.key, required this.status, required this.text, this.sub});
  final TaskStatus status;
  final String text;
  final String? sub;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // As tall as the first line at any text size, so the mark stays
          // on its centre.
          SizedBox(
            width: 22,
            height: MediaQuery.textScalerOf(context).scale(_big) * 1.45,
            child: Center(child: _mark()),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text,
                      style: sans(_big, height: 1.45, color: AppColors.fg1)),
                  if (sub != null && sub!.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(sub!,
                          style:
                              sans(_small, height: 1.4, color: AppColors.fg3)),
                    ),
                ]),
          ),
        ]),
      );

  Widget _mark() => switch (status) {
        TaskStatus.blocked || TaskStatus.inReview => Container(
            width: 9,
            height: 9,
            decoration:
                BoxDecoration(color: MK.amber, shape: BoxShape.circle)),
        TaskStatus.inProgress => MkMorph(size: 16, color: AppColors.fg2),
        TaskStatus.done => Container(
            width: 20,
            height: 20,
            decoration:
                BoxDecoration(color: AppColors.fg3, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: AppIcon('check', size: 13, color: AppColors.bg)),
        TaskStatus.failed || TaskStatus.cancelled =>
          AppIcon('x', size: 16, color: AppColors.fg3),
        TaskStatus.todo => const _DashedRing(size: 18),
      };
}

class _DashedRing extends StatelessWidget {
  const _DashedRing({required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(size), painter: _DashPainter(AppColors.fg3));
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final r = Rect.fromLTWH(1, 1, size.width - 2, size.height - 2);
    const n = 10;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(r, i * 2 * math.pi / n, math.pi / n, false, p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// A resource: an icon in a soft tile, a title and a quiet line.
class TaskResourceRow extends StatelessWidget {
  const TaskResourceRow(
      {super.key,
      required this.icon,
      required this.title,
      this.sub,
      this.onTap});
  final String icon;
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        label: sub == null ? title : '$title, $sub',
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(12)),
                  alignment: Alignment.center,
                  child: AppIcon(icon, size: 19, color: AppColors.fg2),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: sans(_big, height: 1.35, color: AppColors.fg1)),
                        if (sub != null && sub!.isNotEmpty)
                          Text(sub!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(_small, color: AppColors.fg3)),
                      ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

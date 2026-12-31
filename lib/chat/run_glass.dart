// Phone: a run's tools as small overlapping circles on the message they led
// to, at the chat's right edge, opening into the bottom panel with its
// steps. Messages with other agents ride along as faces and open into the
// same kind of panel as real bubbles. The circles and faces are the
// desktop's own; the phone sizes their targets for a finger.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import 'chat_faces.dart';
import '../menu_widgets.dart' show AppSheetSurface;
import '../morph_sheet.dart' show showSpringSheet;
import '../tool_sheet.dart' show ToolBatch;
import 'activity_sheet.dart' show SheetTitleBar, showActivitySheet;
import '../chat/signal_row.dart' show agentDisplayName, agentNames;
import '../desk/reader/agent_notes.dart' show AgentNote, FaceDot;
import '../desk/reader/work_log.dart' show StepDot, runKinds, kNoteKind;
import '../desk_tokens.dart' show Desk;
import '../mochi.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../tool_activity.dart';
import '../widgets.dart' show tapHaptic;
import 'model/step.dart' show stepStopped;

const double _step = StepDot.size - 4;

String _name(String id) => agentDisplayName(id, agentNames.value);

bool _failed(ToolStep s) => s.failed && !stepStopped(s);

/// A run's circles and the faces of the agents its message heard from,
/// on one line at the chat's right edge, under the message. One tap opens
/// the glass; each mark is a finger-sized target.
class PhoneRunTag extends StatefulWidget {
  const PhoneRunTag(
      {super.key,
      this.steps = const [],
      this.notes = const [],
      this.client,
      this.took,
      this.onOpenFile,
      this.height = 40});
  final double height;
  final List<ToolStep> steps;
  final List<AgentNote> notes;
  final DaemonClient? client;
  final Duration? took;
  final void Function(String path)? onOpenFile;

  @override
  State<PhoneRunTag> createState() => _PhoneRunTagState();
}

class _PhoneRunTagState extends State<PhoneRunTag> {
  bool _open = false;

  /// Phone: the run opens in the bottom panel, at [at] when given (the
  /// first failure); messages with other agents open in the same kind of
  /// panel, as bubbles.
  Future<void> _show({required bool notes, int? at}) async {
    if (_open) return;
    tapHaptic();
    setState(() => _open = true);
    if (notes) {
      await showNotesSheet(context, notes: widget.notes);
    } else {
      final client = widget.client;
      if (client != null) {
        await showActivitySheet(context,
            client: client,
            batch: ValueNotifier<ToolBatch>(ToolBatch(widget.steps)),
            initial: at,
            took: widget.took,
            onOpenFile: widget.onOpenFile);
      }
    }
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final notes = widget.notes;
    final failed = steps.where(_failed).length;
    final quiet = sans(13, height: 18 / 13, color: Desk.time, tabular: true);
    final out = <Widget>[];
    if (notes.isNotEmpty) {
      final who = <String>[];
      for (final n in notes) {
        if (!who.contains(n.agentId)) who.add(n.agentId);
      }
      final shown = who.take(3).toList();
      final allOut = notes.every((n) => n.outbound);
      out.add(_Target(
        height: widget.height,
        key: const ValueKey('run-faces'),
        label: '${notes.length} ${notes.length == 1 ? 'message' : 'messages'} '
            '${allOut ? 'to' : 'with'} ${who.map(_name).join(', ')}',
        onTap: () => _show(notes: true),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          // A chat with one agent shows no faces: the chat bubble's circle.
          if (!ChatFaces.of(context))
            const StepDot(kNoteKind)
          else
            SizedBox(
              width: FaceDot.size + (shown.length - 1) * _step,
              height: FaceDot.size,
              child: Stack(clipBehavior: Clip.none, children: [
                for (var i = shown.length - 1; i >= 0; i--)
                  Positioned(
                      left: i * _step,
                      child: FaceDot(shown[i], ringed: true, out: allOut)),
              ]),
            ),
          const SizedBox(width: 6),
          Text('${notes.length}', style: quiet),
        ]),
      ));
    }
    if (steps.isNotEmpty) {
      final kinds = runKinds(steps);
      final more = kinds.length > 4 ? kinds.length - 3 : 0;
      final dots = more > 0 ? _keepFailed(kinds, 3) : kinds;
      final n = dots.length + (more > 0 ? 1 : 0);
      out.add(_Target(
        height: widget.height,
        key: const ValueKey('run-marks'),
        label: [
          '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}',
          if (failed > 0) '$failed failed',
        ].join(', '),
        onTap: () => _show(notes: false),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: StepDot.size + (n - 1) * _step + (more > 0 ? 8 : 0),
            height: StepDot.size,
            child: Stack(clipBehavior: Clip.none, children: [
              if (more > 0)
                Positioned(left: dots.length * _step, child: _More(more)),
              for (var i = dots.length - 1; i >= 0; i--)
                Positioned(
                    left: i * _step,
                    child: StepDot(dots[i].kind,
                        failed: dots[i].failed, ringed: true)),
            ]),
          ),
          const SizedBox(width: 8),
          Text('${steps.length}', style: quiet),
        ]),
      ));
      if (failed > 0) {
        // "1 failed" opens the panel at the first failure.
        out.add(_Target(
          height: widget.height,
          key: const ValueKey('run-failed'),
          label: '$failed failed, opens the first failure',
          onTap: () => _show(notes: false, at: steps.indexWhere(_failed)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('· ', style: quiet),
            Text('$failed failed',
                style: quiet.copyWith(color: AppColors.danger)),
          ]),
        ));
      }
    }
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Align(
        alignment: Alignment.centerRight,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, w) in out.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            w,
          ],
        ]),
      ),
    );
  }
}

/// The first [n] kinds, but a kind that failed keeps its own circle.
List<({String kind, bool failed, int n})> _keepFailed(
    List<({String kind, bool failed, int n})> all, int n) {
  final keep = <int>{
    for (final (i, k) in all.indexed)
      if (k.failed) i
  };
  for (var i = 0; i < all.length && keep.length < n; i++) {
    keep.add(i);
  }
  final pick = keep.toList()..sort();
  return [for (final i in pick.take(math.max(n, 1))) all[i]];
}

class _More extends StatelessWidget {
  const _More(this.n);
  final int n;
  @override
  Widget build(BuildContext context) => Container(
        height: StepDot.size,
        constraints: const BoxConstraints(minWidth: StepDot.size),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
            color: Color.alphaBlend(
                AppColors.fg1.withValues(alpha: .1), AppColors.surface1),
            border: Border.all(color: AppColors.surface1, width: 1.5),
            borderRadius: BorderRadius.circular(StepDot.size / 2)),
        alignment: Alignment.center,
        child: Text('+$n',
            style: sans(10.5, height: 1, color: AppColors.fg2, tabular: true)),
      );
}

/// A finger-sized target around a small mark.
class _Target extends StatelessWidget {
  const _Target(
      {super.key,
      required this.label,
      required this.onTap,
      required this.child,
      this.height = 40});
  final double height;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        hint: 'Opens the details',
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Align(
                  widthFactor: 1,
                  alignment: Alignment.centerRight,
                  child: child),
            ),
          ),
        ),
      );
}

/// Messages with other agents in the same bottom panel as a run's steps,
/// as real bubbles: theirs at the left with their face and name, this
/// agent's to them at the right, both grey (only your own are blue).
Future<void> showNotesSheet(BuildContext context,
    {required List<AgentNote> notes}) {
  final who = <String>[];
  for (final n in notes) {
    if (!who.contains(n.agentId)) who.add(n.agentId);
  }
  final title = notes.every((n) => n.outbound)
      ? 'To ${who.map(_name).join(' and ')}'
      : 'With ${who.map(_name).join(' and ')}';
  final faces = ChatFaces.of(context);
  return showSpringSheet<void>(context, builder: (ctx, scroll) {
    final h = math.min(MediaQuery.of(ctx).size.height * 0.78, 640.0);
    return ChatFaces(
        show: faces,
        child: Material(
          type: MaterialType.transparency,
          child: AppSheetSurface(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SheetTitleBar(
                    title: title,
                    leadingIcon: 'x',
                    leadingLabel: 'Close',
                    onLeading: () => Navigator.of(ctx).maybePop(),
                  ),
                  Flexible(
                    child: ListView(
                      key: const ValueKey('notes-sheet'),
                      controller: scroll,
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(
                          6, 4, 6, 16 + MediaQuery.of(ctx).padding.bottom),
                      children: [for (final n in notes) _NoteBubble(n)],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ));
  });
}

class _NoteBubble extends StatelessWidget {
  const _NoteBubble(this.note);
  final AgentNote note;

  @override
  Widget build(BuildContext context) {
    final name = _name(note.agentId);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.fg1
            .withValues(alpha: note.outbound ? .06 : (Desk.light ? .07 : .09)),
        borderRadius: BorderRadius.circular(18),
      ),
      child:
          Text(note.body, style: sans(15, height: 1.4, color: AppColors.fg1)),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(note.outbound ? 48 : 10, 6, 10, 6),
      child: Column(
        crossAxisAlignment:
            note.outbound ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
                left: note.outbound || !ChatFaces.of(context) ? 0 : 36,
                right: 4,
                bottom: 4),
            child: Text(note.outbound ? 'To $name' : name,
                style: sans(12.5, color: AppColors.fg3)),
          ),
          if (note.outbound || !ChatFaces.of(context))
            bubble
          else
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              AgentMochi(note.agentId, size: 28),
              const SizedBox(width: 8),
              Flexible(child: bubble),
            ]),
        ],
      ),
    );
  }
}

/// How wide [PhoneRunTag] draws, so a message can leave it room.
double phoneRunTagWidth(BuildContext context,
    {List<ToolStep> steps = const [], List<AgentNote> notes = const []}) {
  final ts = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
  double text(String t) => (TextPainter(
          text: TextSpan(text: t, style: sans(13, tabular: true)),
          textDirection: TextDirection.ltr,
          textScaler: ts)
        ..layout())
      .width;
  var w = 0.0;
  if (notes.isNotEmpty) {
    final who = {for (final n in notes) n.agentId}.length.clamp(1, 3);
    w += 6 + FaceDot.size + (who - 1) * _step + 6 + text('${notes.length}');
    w = math.max(w, 44);
  }
  if (steps.isNotEmpty) {
    final kinds = runKinds(steps).length;
    final n = kinds > 4 ? 4 : kinds;
    var part = 6 +
        StepDot.size +
        (n - 1) * _step +
        (kinds > 4 ? 8 : 0) +
        8 +
        text('${steps.length}');
    if (w > 0) w += 2;
    w += math.max(part, 44);
    final failed = steps.where(_failed).length;
    if (failed > 0) w += 2 + math.max(6 + text('· $failed failed'), 44);
  }
  return w;
}

/// An agent's message with its marks: on its last line, at the right edge,
/// when there is room; else on a short line of their own under it.
class PhoneMarkedReply extends StatelessWidget {
  const PhoneMarkedReply(
      {super.key,
      required this.text,
      required this.style,
      required this.tagWidth,
      required this.child,
      required this.tag});

  /// The message as plain text, to find how long its last line runs.
  final String text;
  final TextStyle? style;
  final double tagWidth;
  final Widget child;
  final Widget tag;

  static final _md = RegExp(r'[*_`#>\[\]]|\(https?://[^)]*\)');

  bool _fits(BuildContext context, double width) {
    final paras = text.trim().split(RegExp(r'\n\s*\n'));
    final last = paras.last;
    if (RegExp(r'^\s*([-*+]|\d+\.|```|\|)', multiLine: true).hasMatch(last)) {
      return false;
    }
    // The reply's own padding can wrap a word earlier or later than a plain
    // measure, so the last line must leave room either way.
    bool leaves(double w) {
      final p = TextPainter(
        text: TextSpan(text: last.replaceAll(_md, ''), style: style),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: w);
      final lines = p.computeLineMetrics();
      return lines.isNotEmpty && lines.last.width + tagWidth + 12 <= width;
    }

    return leaves(width) && leaves(width - 24);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        if (_fits(context, c.maxWidth)) {
          return Stack(children: [
            ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Align(alignment: Alignment.bottomLeft, child: child)),
            Positioned(right: 0, bottom: 0, child: tag),
          ]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [child, tag],
        );
      });
}

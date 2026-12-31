import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chat/signal_row.dart'
    show agentDisplayName, agentNames, knownAgentId;
import '../../desk_tokens.dart';
import '../../mochi.dart' show AgentMochi;
import '../../theme.dart';
import '../../widgets.dart';
import '../../keyboard_moves.dart' show OneLit;
import '../desk_rail.dart' show deskFocusRing;
import 'density.dart';
import '../../app_popover.dart' show DeskGlass;
import 'work_log.dart' show RunMotion, kGridText, kGlassSteps, showClusterGlass;

/// Words between this chat's agent and another one: a message in, a reply
/// out, a handoff, a board post.
typedef AgentNote = ({
  String key,
  String agentId,
  String body,
  bool outbound,
  bool urgent,
});

/// An agent's face, or a neutral mark when the sender names no agent we
/// know of: never a face made up from some other string.
Widget agentFace(String agentId, {required double size}) =>
    ValueListenableBuilder<Map<String, String>>(
      valueListenable: agentNames,
      builder: (context, names, _) => switch (knownAgentId(agentId, names)) {
        final id? => AgentMochi(id, size: size, tile: false),
        null => SizedBox.square(
            dimension: size,
            child: Center(
                child:
                    AppIcon('user', size: size * 0.72, color: AppColors.fg3))),
      },
    );

/// An agent's face, the size of a tool's circle.
class FaceDot extends StatelessWidget {
  const FaceDot(this.agentId,
      {super.key,
      this.fill = 1,
      this.fresh = false,
      this.out = false,
      this.ringed = false});
  final String agentId;

  /// In an overlapping cluster: solid, with a ring of the chat's ground.
  final bool ringed;
  final double fill;

  /// New and not yet answered: a small dot that stays while it is shut.
  final bool fresh;

  /// Sent by this chat's agent to that one.
  final bool out;
  static const double size = 18;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: Stack(clipBehavior: Clip.none, children: [
          // The face alone, with no disc behind it: a disc is a tool's mark.
          // In an overlapping cluster each face keeps a thin cut of the
          // chat's ground, so it reads apart from the one under it.
          Positioned.fill(
            child: ringed
                ? DecoratedBox(
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, color: AppColors.surface1))
                : const SizedBox(),
          ),
          Center(child: agentFace(agentId, size: size - 1)),
          if (out)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: 10,
                height: 10,
                decoration:
                    BoxDecoration(color: Desk.ground, shape: BoxShape.circle),
                child: Center(
                    child:
                        AppIcon('arrow-right', size: 8, color: AppColors.fg2)),
              ),
            ),
          if (fresh)
            // The sidebar's own unread mark: a small ring on a disc.
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                    color: AppColors.surface1, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Desk.badgeIcon, width: 1.5),
                  ),
                ),
              ),
            ),
        ]),
      );
}

String agentNoteName(String id) =>
    agentDisplayName(knownAgentId(id) ?? id, agentNames.value);

/// Messages with other agents at the right of a message: one face per
/// agent, then how many messages at the right edge. Opens like the tool
/// circles: each face flies to its messages' bubbles.
class NoteTag extends StatefulWidget {
  const NoteTag(
      {super.key,
      required this.notes,
      required this.motion,
      this.fresh = false});
  final List<AgentNote> notes;
  final RunMotion motion;
  final bool fresh;

  @override
  State<NoteTag> createState() => _NoteTagState();
}

class _NoteTagState extends State<NoteTag> with OneLit {
  bool _hover = false;
  bool _focus = false;
  bool _glass = false;
  final _faces = GlobalKey();

  Future<void> _tap() async {
    if (!kGlassSteps) return widget.motion.toggle();
    final box = _faces.currentContext?.findRenderObject();
    final tag = context.findRenderObject();
    if (box is! RenderBox || !box.attached || _glass) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    // The transcript's right line, where the counts and your bubbles end.
    RenderObject? row = tag;
    while (row != null &&
        !(row is RenderBox && row.hasSize && row.size.width >= 500)) {
      row = row.parent;
    }
    final right = row is RenderBox
        ? row.localToGlobal(Offset(row.size.width, 0)).dx
        : at.right;
    setState(() => _glass = true);
    await showClusterGlass(context,
        from: at.inflate(3),
        right: right,
        builder: (appear) => NotesGlass(notes: widget.notes, appear: appear));
    if (mounted) setState(() => _glass = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.motion, builder: (context, _) => _tag(context));

  Widget _tag(BuildContext context) {
    final m = widget.motion;
    final notes = widget.notes;
    final who = <String>[];
    for (final n in notes) {
      if (!who.contains(n.agentId)) who.add(n.agentId);
    }
    final shown = who.take(3).toList();
    final lit = this.lit(_hover, _focus);
    final quiet = sans(12,
        height: 16 / 12, color: lit ? AppColors.fg2 : Desk.time, tabular: true);
    final allOut = notes.every((n) => n.outbound);
    final said = [
      '${notes.length} ${notes.length == 1 ? 'message' : 'messages'}',
      allOut ? 'to' : 'with',
      who.map(agentNoteName).join(', '),
    ].join(' ');
    final hidden = !m.reduced && m.t > 0;
    return Semantics(
      button: true,
      expanded: m.open,
      label: [said, if (widget.fresh) 'new'].join(', '),
      excludeSemantics: true,
      child: Transform.translate(
        offset: const Offset(6, 0),
        child: FocusableActionDetector(
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent:
                CallbackAction<ActivateIntent>(onInvoke: (_) => _tap()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _tap,
            child: Tooltip(
              message: said[0].toUpperCase() + said.substring(1),
              waitDuration: const Duration(milliseconds: 500),
              child: Container(
                constraints: const BoxConstraints(minHeight: 24),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: lit ? Desk.hoverFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                foregroundDecoration: deskFocusRing(keyed(_focus), 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Opacity(
                    // The faces stay while the panel is open, so the row never shows a
                    // bare count.
                    opacity: hidden ? 0 : 1,
                    child: Row(
                        key: _faces,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (kGlassSteps)
                            SizedBox(
                              width: FaceDot.size +
                                  (shown.length - 1) * (FaceDot.size - 4),
                              height: FaceDot.size,
                              child: Stack(clipBehavior: Clip.none, children: [
                                for (var i = shown.length - 1; i >= 0; i--)
                                  Positioned(
                                    left: i * (FaceDot.size - 4),
                                    child: FaceDot(shown[i],
                                        ringed: true,
                                        out: allOut),
                                  ),
                              ]),
                            )
                          else
                            for (final (i, id) in shown.indexed) ...[
                              if (i > 0) const SizedBox(width: 3),
                              KeyedSubtree(
                                key: m.dots.putIfAbsent(id, GlobalKey.new),
                                child: FaceDot(id,
                                    out: allOut),
                              ),
                            ],
                          if (who.length > shown.length) ...[
                            const SizedBox(width: 3),
                            Text('+${who.length - shown.length}', style: quiet),
                          ],
                        ]),
                  ),
                  const SizedBox(width: 8),
                  // New and not answered yet: the count is lit, and no mark
                  // sits on a face, where it read as a glitch.
                  Text('${notes.length}',
                      style: widget.fresh
                          ? quiet.copyWith(
                              color: AppColors.fg1, fontWeight: FontWeight.w500)
                          : quiet),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The messages once their faces open: one small bubble each, the face
/// and the first words; a bubble opens on its own to the whole message.
class NoteBubbles extends StatefulWidget {
  const NoteBubbles({super.key, required this.notes, required this.motion});
  final List<AgentNote> notes;
  final RunMotion motion;

  @override
  State<NoteBubbles> createState() => _NoteBubblesState();
}

class _NoteBubblesState extends State<NoteBubbles> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: widget.motion, builder: (c, _) => _bubbles(c));

  Widget _bubbles(BuildContext context) {
    final m = widget.motion;
    m.landing.clear();
    final n = widget.notes.length;
    return Padding(
      padding: EdgeInsets.only(left: TranscriptGrid.of(context).card),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, note) in widget.notes.indexed) ...[
              if (i > 0) const SizedBox(height: 4),
              _unfold(
                m,
                i,
                n,
                _NoteBubble(
                  key: m.landingKey(note.key, note.agentId, i,
                      anchor: const Offset(15, 13)),
                  note: note,
                  open: _open.contains(note.key),
                  width: box.maxWidth,
                  hideFace: m.flying(i, n),
                  onTap: () {
                    m.holdAWhile();
                    setState(() {
                      if (!_open.remove(note.key)) _open.add(note.key);
                    });
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _unfold(RunMotion m, int i, int n, Widget child) {
    if (m.reduced) return child;
    final q = m.rowProgress(i, n);
    if (q >= 1) return child;
    final v = Curves.easeOutCubic.transform(q);
    return ClipRect(
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: math.min(1, v * 1.4),
        child: Opacity(
          opacity: math.min(1, q * 1.6),
          child: Transform.scale(
              scale: .7 + .3 * v,
              alignment: Alignment.centerLeft,
              child: child),
        ),
      ),
    );
  }
}

class _NoteBubble extends StatefulWidget {
  const _NoteBubble({
    super.key,
    required this.note,
    required this.open,
    required this.width,
    required this.onTap,
    this.hideFace = false,
  });
  final AgentNote note;
  final bool open;
  final double width;
  final VoidCallback onTap;
  final bool hideFace;

  @override
  State<_NoteBubble> createState() => _NoteBubbleState();
}

class _NoteBubbleState extends State<_NoteBubble> with OneLit {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final open = widget.open;
    final lit = this.lit(_hover, _focus);
    final who = agentNoteName(note.agentId);
    final lead = note.outbound ? 'To $who' : who;
    final first = note.body.trim().split('\n').first;
    // A tone that is neither yours nor this chat's agent: a faint violet.
    final tone = const Color(0xFF8B7CF6);
    final fill = tone.withValues(alpha: lit ? .16 : .1);
    final name = sans(12, height: 18 / 12, color: AppColors.fg1);
    final words = sans(12, height: 18 / 12, color: AppColors.fg2);
    final face = SizedBox(
      width: 18,
      height: 18,
      child: widget.hideFace
          ? null
          : FaceDot(note.agentId, out: note.outbound, fill: 0),
    );
    final head = Row(
        mainAxisSize: open ? MainAxisSize.max : MainAxisSize.min,
        children: [
          face,
          const SizedBox(width: 6),
          Text(lead, style: name),
          if (note.urgent) ...[
            const SizedBox(width: 6),
            Text('Urgent', style: words.copyWith(color: Desk.amber)),
          ],
          if (!open) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(first,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: words),
            ),
          ],
        ]);
    final body = AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: Container(
        width: open ? widget.width : null,
        constraints: BoxConstraints(maxWidth: widget.width),
        padding: open
            ? const EdgeInsets.fromLTRB(6, 4, 12, 9)
            : const EdgeInsets.fromLTRB(6, 3, 12, 3),
        decoration:
            BoxDecoration(color: fill, borderRadius: BorderRadius.circular(12)),
        foregroundDecoration: deskFocusRing(keyed(_focus), 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            head,
            if (open) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: SelectableText(note.body.trim(),
                    style: sans(13, height: 19 / 13, color: AppColors.fg1)),
              ),
            ],
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      expanded: open,
      label: '$lead: ${note.body.trim()}',
      excludeSemantics: !open,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        mouseCursor: SystemMouseCursors.click,
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
        },
        child: GestureDetector(
            behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: body),
      ),
    );
  }
}

/// A face as it flies, for [RunMotion.flyer].
Widget faceFlyer(String kind, bool failed, double fill) =>
    FaceDot(kind, fill: fill);

const bool kNotesRight = kStepsRight;

/// The messages in floating glass: each a real message bubble with its
/// sender's face and name, what came in on the left and what this chat's
/// agent sent on the right, as in a chat.
class NotesGlass extends StatelessWidget {
  const NotesGlass({super.key, required this.notes, required this.appear});
  final List<AgentNote> notes;
  final Animation<double> appear;

  @override
  Widget build(BuildContext context) {
    final who = <String>[];
    for (final n in notes) {
      if (!who.contains(n.agentId)) who.add(n.agentId);
    }
    // The glass is the only box: the words sit on it, under one line with
    // the writer's face and name; a run from one writer shares that line.
    final groups = <List<AgentNote>>[];
    for (final n in notes) {
      final last = groups.isEmpty ? null : groups.last.last;
      if (last != null &&
          last.agentId == n.agentId &&
          last.outbound == n.outbound) {
        groups.last.add(n);
      } else {
        groups.add([n]);
      }
    }
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Messages with ${who.map(agentNoteName).join(', ')}',
      child: DeskGlass(
        radius: 14,
        child: ConstrainedBox(
          // As wide as the words need, so one short line makes a small panel.
          constraints: const BoxConstraints(minWidth: 220, maxWidth: 440),
          child: IntrinsicWidth(
            child: FadeTransition(
              opacity: appear,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 12, 16, 14),
                child: SelectionArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, g) in groups.indexed) ...[
                        if (i > 0) const SizedBox(height: 14),
                        _GlassGroup(notes: g, both: who.length > 1),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One writer's run: face and name on one line, the words under the name.
class _GlassGroup extends StatelessWidget {
  const _GlassGroup({required this.notes, required this.both});
  final List<AgentNote> notes;

  /// More than one agent in the thread: a reply names who it went to.
  final bool both;

  @override
  Widget build(BuildContext context) {
    final first = notes.first;
    final out = first.outbound;
    final name = agentNoteName(first.agentId);
    final words = sans(14, height: 20 / 14, color: AppColors.fg1);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: 18,
          child: out
              ? Center(
                  child: AppIcon('arrow-right', size: 13, color: AppColors.fg3))
              : agentFace(first.agentId, size: 18),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(out ? 'Reply to $name' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(12.5,
                  height: 18 / 12.5,
                  weight: W.label,
                  color: out ? AppColors.fg2 : AppColors.fg1)),
        ),
      ]),
      for (final (i, n) in notes.indexed)
        Padding(
          padding: EdgeInsets.only(left: 26, top: i == 0 ? 3 : 8),
          child: Text(n.body.trim(), style: words),
        ),
    ]);
  }
}

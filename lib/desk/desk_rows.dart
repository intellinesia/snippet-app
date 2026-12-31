import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../diff_counts.dart';
import '../keyboard_moves.dart';
import '../mochi.dart' show AgentMochi;
import '../models.dart' show LimitStop;
import '../page_action.dart';
import '../approval_answers.dart';
import '../screens/routing_screen.dart' show limitLabel;
import '../session_quick_send.dart' show approvalRequestId;
import '../settled_sessions.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import 'approval_card.dart';
import 'desk_faces.dart';
import 'desk_list_model.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;
import 'desk_seam.dart';
import 'desk_status_row.dart';
import 'desk_tip.dart';
import '../fill_decoration.dart';

const double _radius = 11;

TextStyle deskRowTitle(Color color, {bool strong = false}) {
  final style = sans(14.5,
      weight: W.label, height: 18 / 14.5, spacing: -0.012 * 14.5, color: color);
  return strong ? style.copyWith(fontWeight: FontWeight.w500) : style;
}

TextStyle deskRowSecond(Color color, {bool strong = false}) =>
    sans(13, height: 18 / 13, color: color, weight: strong ? W.label : null);

String deskItemAge(DeskItem i) {
  final s = i.session;
  if (s != null && s.settled) {
    final left = settledDaysLeft(s);
    return left == null ? 'Settled' : '${left}d left';
  }
  return relativeTime(i.at);
}

/// Why a session is idle at a usage limit, with the reset while it is ahead.
String deskLimitText(LimitStop limit) {
  final at = limit.resetsAt ?? 0;
  return at * 1000 > DateTime.now().millisecondsSinceEpoch
      ? 'Limit reached, resets ${limitLabel(at)}'
      : 'Stopped at a usage limit';
}

/// Title, state, preview, age.
String deskItemSpoken(DeskItem i, {bool draft = false}) => [
      i.title,
      if (i.ask != null) i.ask!.reason,
      if (i.ask?.detail != null) i.ask!.detail!,
      if (i.working) 'Working',
      if (i.settled) 'Settled',
      if (i.limit case final limit?) deskLimitText(limit),
      i.unreadWords,
      if (i.pinnedAt != null) 'Pinned',
      if (draft) 'Draft',
      if (i.ask == null && i.limit == null)
        i.working
            ? deskRepo(i)
            : i.preview.isEmpty && i.isSession
                ? 'No report'
                : i.preview,
      deskItemAge(i),
    ].where((s) => s.isNotEmpty).join(', ');

/// A row's second line: what it says, then [facts] at the end. Large text gives
/// the facts a line of their own.
class DeskSecondLine extends StatelessWidget {
  const DeskSecondLine({super.key, required this.said, required this.facts});
  final Widget said;
  final List<Widget> facts;

  @override
  Widget build(BuildContext context) {
    if (facts.isEmpty) return said;
    if (largeDesktopText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        said,
        Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: facts),
      ]);
    }
    return Row(children: [
      Expanded(child: said),
      for (final (i, fact) in facts.indexed) ...[
        SizedBox(width: i == 0 ? 16 : 7),
        fact,
      ],
    ]);
  }
}

/// A status in a second line. Large text wraps it instead of cutting it.
class DeskSecondStatus extends StatelessWidget {
  const DeskSecondStatus(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final large = largeDesktopText(context);
    return Text(text,
        maxLines: large ? null : 1,
        softWrap: large,
        overflow: large ? TextOverflow.visible : TextOverflow.ellipsis,
        style: style);
  }
}

/// A section's name, plain: no line or box, in the same type as the task
/// list's headings.
class DeskSectionLabel extends StatelessWidget {
  const DeskSectionLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 30),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(label,
                  style: sans(13.5, weight: W.label, color: Desk.listTitle)),
            ),
          ),
        ),
      );
}

/// "Show 12 more" and the like at the end of a list: a small quiet button at
/// the rows' text edge. Its light is a snug pill round its words, not the
/// width of the rows.
class DeskMoreButton extends StatefulWidget {
  const DeskMoreButton(this.label,
      {super.key, required this.onTap, this.busy = false});
  final String label;
  final VoidCallback? onTap;

  /// Loading what it asked for: the words say so and it takes no press.
  final bool busy;

  @override
  State<DeskMoreButton> createState() => _DeskMoreButtonState();
}

class _DeskMoreButtonState extends State<DeskMoreButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null && !widget.busy;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Listener(
        onPointerDown: (_) => setState(() => _down = true),
        onPointerUp: (_) => setState(() => _down = false),
        onPointerCancel: (_) => setState(() => _down = false),
        child: Align(
          alignment: Alignment.centerLeft,
          child: DeskPress(
            label: widget.busy ? 'Loading' : widget.label,
            enabled: on,
            onTap: on ? widget.onTap! : () {},
            builder: (context, state) => AnimatedContainer(
              duration: deskFade(context),
              constraints: const BoxConstraints(minHeight: 30),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: FillDecoration(
                  color: AppColors.fg1.withValues(
                      alpha: !on
                          ? 0
                          : _down && state.hover
                              ? 0.11
                              : state.hover
                                  ? 0.075
                                  : 0),
                  borderRadius: BorderRadius.circular(Desk.buttonRadius(30))),
              foregroundDecoration:
                  deskFocusRing(state.focus, Desk.buttonRadius(30)),
              child: Text(widget.busy ? 'Loading' : widget.label,
                  style: sans(13,
                      height: 18 / 13,
                      color:
                          on && state.hover ? AppColors.fg1 : AppColors.fg2)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A fill with a 1px light along its top edge.
class DeskRaised extends StatelessWidget {
  const DeskRaised(
      {super.key,
      required this.fill,
      this.edge,
      this.shadow = const [],
      this.focus,
      this.radius = _radius});
  final Color fill;
  final Color? edge;
  final List<BoxShadow> shadow;
  final bool? focus;
  final double radius;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: deskFade(context),
        clipBehavior: Clip.antiAlias,
        // One fill, drawn once: a see-through hover drawn on two layers was
        // twice as strong, and an edge under a fading fill showed through it.
        decoration: FillDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: shadow),
        foregroundDecoration: deskFocusRing(focus ?? false, radius),
        // The edge: a line along the top, inside the rounded corners.
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedContainer(
            duration: deskFade(context),
            height: 1,
            decoration: FillDecoration(color: edge ?? fill.fade(0)),
          ),
        ),
      );
}

/// A row's face: 24, or as tall as the title's line once that is taller.
double deskRowFace(BuildContext context) =>
    math.max(24, scaledChrome(context, 18));

/// Beside large text a face sits level with the title, not the whole row.
Widget _levelWithTitle(BuildContext context, Widget face) =>
    largeDesktopText(context)
        ? SizedBox(
            height: scaledChrome(context, 18),
            child: Center(widthFactor: 1, child: face))
        : face;

/// On the title's line: always for a small lead glyph.
Widget _onTitle(BuildContext context, Widget child, bool always) => always
    ? SizedBox(
        height: math.max(18, scaledChrome(context, 18)),
        child: Center(widthFactor: 1, child: child))
    : _levelWithTitle(context, child);

/// A title with [end] at the right of its line.
Widget _withEnd(Widget title, Widget? end) => end == null
    ? title
    : Row(children: [
        Expanded(child: title),
        const SizedBox(width: 10),
        end,
      ]);

Widget _face(BuildContext context, DeskItem item) {
  final size = deskRowFace(context);
  return SizedBox(
    width: size,
    child: Center(
      child: DeskFaces(
        ids: item.faces,
        size: size,
        group: item.group != null,
        groupFace: size * 14 / 24,
        groupSize: Size(size, size * 23 / 24),
      ),
    ),
  );
}

/// A session, chat or group on two lines. What can be done with it is in its
/// menu.
class DeskListRow extends StatefulWidget {
  const DeskListRow({
    super.key,
    required this.item,
    required this.onOpen,
    this.onOpenNew,
    this.onMenu,
    this.face,
    this.lead,
    this.titleEnd,
    this.second,
    this.spoken,
    this.strong,
    this.buttons = const [],
    this.selected = false,
    this.checked,
    this.draft = false,
    this.lines = true,
    this.renameField,
    this.focusNode,
    this.mark,
  });

  final DeskItem item;
  final VoidCallback onOpen;
  final VoidCallback? onOpenNew;
  final void Function(Offset point)? onMenu;

  /// In place of the item's face, in the same 24 box.
  final Widget? face;

  /// A small glyph on the title's line in place of the face, for the calm
  /// task rows.
  final Widget? lead;

  /// A small mark after the agent's face on the second line, such as the
  /// model's provider. A calm row with a mark and no [lead] has no face
  /// column: its title starts at the row's left edge.
  final Widget? mark;

  /// At the end of the title's line, such as the time.
  final Widget? titleEnd;

  /// In place of the second line; gets its colour and whether [buttons] show.
  final Widget Function(BuildContext context, Color color, bool lit)? second;

  /// In place of the spoken label.
  final String? spoken;

  /// Bright, bold title; decided from the item when null.
  final bool? strong;

  /// Shown under the pointer.
  final List<DeskRowButton> buttons;
  final bool selected;

  /// Ticked or not while picking several; null otherwise.
  final bool? checked;
  final bool draft;

  /// Shows the lines a session added and removed.
  final bool lines;

  /// Replaces the title while renaming.
  final Widget? renameField;
  final FocusNode? focusNode;

  @override
  State<DeskListRow> createState() => _DeskListRowState();
}

class _DeskListRowState extends State<DeskListRow> with KeyFocusMark {
  bool _hover = false;

  /// The quiet task and session rows: a status line under the title.
  bool get _calm => widget.lead != null || widget.mark != null;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final picking = widget.checked != null;
    final selected = widget.selected && !picking;
    final renaming = widget.renameField != null;
    final buttons = widget.buttons;
    final lit =
        (_hover || keyFocus) && !picking && !renaming && buttons.isNotEmpty;
    final strong = selected ||
        (widget.strong ?? (item.unread || item.working || item.ask != null));
    final ink = selected
        ? Desk.onSelected
        : item.settled
            ? Desk.secondText
            : strong
                ? Desk.listTitleStrong
                : Desk.listTitle;
    final second = selected ? Desk.rowSelectedSecond : Desk.secondText;

    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.renameField ??
            _withEnd(
                _TitleWithTag(
                    title: Text(item.title,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: deskRowTitle(ink, strong: strong)),
                    // A calm row says what it waits on in its status.
                    ask: _calm ? null : item.ask),
                lit ? null : widget.titleEnd ?? _calmEnd(strong)),
        widget.second?.call(context, second, lit) ??
            (_calm
                ? _calmSecond(context, second)
                : _secondLine(context, second, lit)),
      ],
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: focusChanged,
        child: Stack(children: [
          if (!renaming)
            Positioned.fill(
              child: DeskPress(
                label:
                    widget.spoken ?? deskItemSpoken(item, draft: widget.draft),
                selected: picking ? widget.checked : selected,
                focusNode: widget.focusNode,
                onTap: widget.onOpen,
                onMiddle: picking ? null : widget.onOpenNew,
                onMenu: picking ? null : widget.onMenu,
                builder: (context, state) => DeskRaised(
                  fill: selected
                      ? Desk.rowSelected
                      : widget.checked ?? false
                          ? Desk.hoverFill
                          // Clear, so the row above keeps its shadow.
                          : Desk.hoverFill.fade(0),
                  edge: selected ? Desk.rowSelectedEdge : null,
                  shadow: selected ? Desk.rowSelectedShadow : const [],
                  focus: state.focus,
                ),
              ),
            ),
          IgnorePointer(
            ignoring: !renaming,
            child: ExcludeSemantics(
              excluding: !renaming,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(10, _calm ? 7 : 5,
                      lit ? 16 + 34.0 * buttons.length : 10, _calm ? 7 : 5),
                  child: Row(
                      crossAxisAlignment: largeDesktopText(context) || _calm
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.center,
                      children: [
                        if (picking) ...[
                          _onTitle(context, _Check(widget.checked!), _calm),
                          const SizedBox(width: 10),
                        ],
                        if (widget.lead case final lead?) ...[
                          _onTitle(context, lead, true),
                          const SizedBox(width: 10),
                        ] else if (widget.mark != null) ...[
                          // The title starts at the left edge, in line with the
                          // day headings; the agent and model are on the line
                          // under it.
                        ] else ...[
                          _levelWithTitle(
                              context, widget.face ?? _face(context, item)),
                          const SizedBox(width: 11),
                        ],
                        Expanded(child: text),
                      ]),
                ),
              ),
            ),
          ),
          if (lit)
            Positioned(
              right: 10,
              top: 0,
              bottom: 0,
              child: Row(spacing: 4, children: buttons),
            ),
        ]),
      ),
    );
  }

  /// A calm row's time, or what is new, at the end of its title's line.
  Widget? _calmEnd(bool strong) {
    if (!_calm) return null;
    final item = widget.item;
    final unread = item.unread && !widget.draft;
    final age = widget.draft
        ? 'Draft'
        : unread
            ? item.unreadWords
            : deskItemAge(item);
    if (age.isEmpty) return null;
    final selected = widget.selected && widget.checked == null;
    return Text(age,
        key: const ValueKey('row-time'),
        style: unread
            ? deskRowSecond(selected ? Desk.onSelected : Desk.listTitleStrong,
                strong: true)
            : deskRowSecond(
                selected ? Desk.rowSelectedSecond : Desk.secondText));
  }

  /// A calm row's second line: the very small face, the status in its colour
  /// and a few words that fade at the edge, then the lines it changed.
  Widget _calmSecond(BuildContext context, Color color) {
    final item = widget.item;
    final (String status, Color ink, String detail) = switch (item) {
      DeskItem(ask: final ask?) => () {
          final (tag, fault) = deskAskTag(ask);
          return (
            tag,
            fault ? DeskStatusInk.blocked : DeskStatusInk.needs,
            ask.detail ?? ''
          );
        }(),
      DeskItem(working: true) => (
          'Working',
          DeskStatusInk.working,
          deskRepo(item)
        ),
      DeskItem(limit: final limit?) => (
          'Paused',
          DeskStatusInk.needs,
          deskLimitText(limit)
        ),
      DeskItem(settled: true) => ('Settled', color, item.preview),
      _ => (
          '',
          color,
          item.preview.isEmpty && item.isSession ? 'No report' : item.preview
        ),
    };
    final diff = widget.lines ? deskDiff(item) : null;
    final agent = item.faces.isEmpty
        ? null
        : AgentMochi(item.faces.first,
            key: const ValueKey('row-small-face'), size: 14, tile: false);
    // The agent's face, then the model it runs on, the same height.
    final mark = widget.mark;
    final face = agent == null && mark == null
        ? null
        : Row(mainAxisSize: MainAxisSize.min, children: [
            if (agent != null) agent,
            if (agent != null && mark != null && mark is! SizedBox)
              const SizedBox(width: 6),
            if (mark != null) mark,
          ]);
    return Row(children: [
      Expanded(
        child: DeskStatusLine(
          status: status,
          color: ink,
          detail: detail,
          detailColor: color,
          lead: face,
        ),
      ),
      if (item.session?.keepAwake ?? false) ...[
        const SizedBox(width: 8),
        AppIcon('lock', size: 12, color: color),
      ],
      if (diff != null && (diff.added > 0 || diff.removed > 0)) ...[
        const SizedBox(width: 8),
        Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
          if (diff.added > 0)
            Text('+${compactCount(diff.added)}',
                style: deskRowSecond(Desk.linesAdded)),
          if (diff.removed > 0)
            Text('−${compactCount(diff.removed)}',
                style: deskRowSecond(Desk.linesRemoved)),
        ]),
      ],
    ]);
  }

  Widget _secondLine(BuildContext context, Color color, bool lit) {
    final item = widget.item;
    final style = deskRowSecond(color);
    Widget line(String text) => Text(text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: style);
    final diff = widget.lines ? deskDiff(item) : null;
    final age = widget.draft
        ? 'Draft'
        : item.unread
            ? item.unreadWords
            : deskItemAge(item);
    final working = widget.selected ? Desk.onSelected : Desk.working;
    final said = Row(children: [
      if (item.working) ...[
        DeskWorkingDot(color: working),
        const SizedBox(width: 7),
        Expanded(
            child: line([
          'Working',
          if (deskRepo(item).isNotEmpty) deskRepo(item),
        ].join(', '))),
      ] else if (item.ask?.detail case final asked?) ...[
        Expanded(child: line(asked)),
      ] else if (item.limit case final limit?) ...[
        AppIcon('timer', size: 13, color: color),
        const SizedBox(width: 6),
        Expanded(child: line(deskLimitText(limit))),
      ] else
        Expanded(
            child: line(item.preview.isEmpty && item.isSession
                ? 'No report'
                : item.preview)),
    ]);
    final facts = [
      if (item.session?.keepAwake ?? false)
        AppIcon('lock', size: 12, color: color),
      if (diff != null)
        Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
          if (diff.added > 0)
            Text('+${compactCount(diff.added)}',
                style: deskRowSecond(Desk.linesAdded)),
          if (diff.removed > 0)
            Text('−${compactCount(diff.removed)}',
                style: deskRowSecond(Desk.linesRemoved)),
        ]),
      if (!lit && age.isNotEmpty)
        Text(age,
            style: item.unread && !widget.draft
                ? deskRowSecond(
                    widget.selected ? Desk.onSelected : Desk.listTitleStrong,
                    strong: true)
                : style),
    ];
    return DeskSecondLine(said: said, facts: facts);
  }
}

/// A title with what it waits on after it; large text puts the tag under it.
class _TitleWithTag extends StatelessWidget {
  const _TitleWithTag({required this.title, required this.ask});
  final Widget title;
  final DeskAsk? ask;

  @override
  Widget build(BuildContext context) {
    final asked = ask;
    if (asked == null) return title;
    if (largeDesktopText(context)) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [title, const SizedBox(height: 2), DeskAskTag(asked)]);
    }
    return Row(children: [
      Flexible(child: title),
      const SizedBox(width: 7),
      DeskAskTag(asked),
    ]);
  }
}

/// What a row waits on, as a small tag after its title.
class DeskAskTag extends StatelessWidget {
  const DeskAskTag(this.ask, {super.key});
  final DeskAsk ask;

  @override
  Widget build(BuildContext context) {
    final (label, fault) = deskAskTag(ask);
    final ink = fault ? Desk.linesRemoved : Desk.needsLabel;
    return Container(
      key: const ValueKey('desk-ask-tag'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: ink.withValues(alpha: Desk.light ? 0.12 : 0.16),
          borderRadius: BorderRadius.circular(5)),
      child: Text(label,
          maxLines: 1,
          softWrap: false,
          style: sans(11.5, height: 14 / 11.5, weight: W.label, color: ink)),
    );
  }
}

/// A button a row shows under the pointer.
class DeskRowButton extends StatelessWidget {
  const DeskRowButton(this.icon, this.label, this.onTap,
      {super.key, this.hint});
  final String icon;
  final String label;
  final VoidCallback onTap;
  final String? hint;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: label,
        state: hint,
        below: true,
        child: DeskPress(
          label: label,
          onTap: onTap,
          builder: (context, state) => Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: state.hover ? Desk.selectedFill : Desk.rowSelected,
                borderRadius: BorderRadius.circular(Desk.buttonRadius(30))),
            foregroundDecoration:
                deskFocusRing(state.focus, Desk.buttonRadius(30)),
            child: AppIcon(icon, size: 16, color: Desk.onSelected),
          ),
        ),
      );
}

class _Check extends StatelessWidget {
  const _Check(this.on);
  final bool on;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: deskFade(context),
        width: 16,
        height: 16,
        alignment: Alignment.center,
        decoration: FillDecoration(
          color: on ? AppColors.accentFill : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
              color: on ? AppColors.accentFill : Desk.secondText, width: 1.5),
        ),
        child:
            on ? AppIcon('check', size: 11, color: AppColors.accentFg) : null,
      );
}

/// Something waiting on the user. Approvals are answered here.
class DeskNeedsCard extends StatefulWidget {
  const DeskNeedsCard({
    super.key,
    required this.item,
    required this.onOpen,
    required this.onOpenNew,
    required this.onDecide,
    this.offline = false,
    this.onMenu,
    this.selected = false,
    this.renameField,
    this.focusNode,
  });

  final DeskItem item;
  final VoidCallback onOpen;
  final VoidCallback onOpenNew;

  /// Sends the decision; false when it did not arrive.
  final Future<bool> Function(bool approve) onDecide;
  final bool offline;
  final void Function(Offset point)? onMenu;
  final bool selected;
  final Widget? renameField;
  final FocusNode? focusNode;

  @override
  State<DeskNeedsCard> createState() => _DeskNeedsCardState();
}

class _DeskNeedsCardState extends State<DeskNeedsCard> {
  bool _sending = false;

  /// The decision that failed to send, offered again.
  bool? _failed;

  ApprovalAnswer? get _shared => ApprovalAnswers.instance.of(
      widget.item.session?.id,
      approvalRequestId(widget.item.session?.attention));

  Object? _askOf(DeskItem i) => '${i.session?.attention}';

  @override
  void didUpdateWidget(DeskNeedsCard old) {
    super.didUpdateWidget(old);
    // A new request on the same session starts clean.
    if (_askOf(old.item) != _askOf(widget.item)) {
      _sending = false;
      _failed = null;
    }
  }

  Future<void> _decide(bool approve) async {
    if (_sending) return;
    final ask = _askOf(widget.item);
    setState(() {
      _sending = true;
      _failed = null;
    });
    var ok = false;
    try {
      ok = await widget.onDecide(approve);
    } catch (_) {}
    if (!mounted || ok || ask != _askOf(widget.item)) return;
    // Sent: the buttons stay off until the card goes with the next refresh.
    setState(() {
      _sending = false;
      _failed = approve;
    });
  }

  /// Lands the keyboard on the card in the chat, which says all of it.
  void _review() {
    if (widget.item.ask?.approval != null) {
      DeskSeam.instance.requestApprovalFocus(widget.item.key);
    }
    widget.onOpen();
  }

  Widget _button(String label,
          {bool primary = false, VoidCallback? onTap, Widget? leading}) =>
      DeskNeedsButton(label, primary: primary, onTap: onTap, leading: leading);

  Widget _buttons(DeskAsk ask, {bool canApprove = true}) {
    final secret = ask.approval?.secret ?? false;
    final note = secret
        ? Row(children: [
            AppIcon('lock', size: 12, color: Desk.secondText),
            const SizedBox(width: 6),
            Flexible(
              child: Text('Uses a secret',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: deskRowSecond(Desk.secondText)),
            ),
          ])
        : null;
    return switch (ask.act) {
      DeskAct.decide => ListenableBuilder(
          listenable: ApprovalAnswers.instance,
          builder: (context, _) => ApprovalFooter(
            state: ApprovalSend.of(_shared,
                busy: _sending,
                failed: switch (_failed) {
                  null => null,
                  true => 'approve',
                  false => 'deny',
                },
                offline: widget.offline),
            left: note,
            ink: Desk.listTitleStrong,
            button: _button,
            onReview: canApprove ? null : _review,
            onDecide: _decide,
          ),
        ),
      _ => Row(children: [
          Expanded(child: note ?? const SizedBox.shrink()),
          const SizedBox(width: 8),
          _button(
              switch (ask.act) {
                DeskAct.answer => 'Answer',
                DeskAct.open => 'Open',
                _ => 'Review',
              },
              onTap: _review),
        ]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final ask = item.ask!;
    final renaming = widget.renameField != null;
    final selected = widget.selected;
    final age =
        deskRowSecond(selected ? Desk.rowSelectedSecond : Desk.secondText);
    final approval = ask.approval;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // What it waits on is a tag on the title line, not a line of its own.
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: widget.renameField ??
                _TitleWithTag(
                    title: Text(item.title,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: deskRowTitle(
                            selected ? Desk.onSelected : Desk.listTitleStrong,
                            strong: true)),
                    ask: ask),
          ),
          const SizedBox(width: 8),
          Text(deskItemAge(item), style: age),
        ]),
        // Unselected, the words share their line with the button below.
        if (ask.detail case final asked? when approval == null && selected)
          Text(asked,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: deskRowSecond(
                  selected ? Desk.rowSelectedSecond : Desk.secondText)),
      ],
    );
    return Stack(children: [
      Positioned.fill(
        child: DeskPress(
          label: deskItemSpoken(item),
          selected: selected,
          focusNode: widget.focusNode,
          onTap: widget.onOpen,
          onMiddle: widget.onOpenNew,
          onMenu: widget.onMenu,
          builder: (context, state) => DeskRaised(
            fill: selected
                ? Desk.rowSelected
                : state.hover
                    ? Desk.hoverFill
                    : Desk.hoverFill.fade(0),
            edge: selected ? Desk.rowSelectedEdge : null,
            shadow: selected ? Desk.rowSelectedShadow : const [],
            focus: state.focus,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IgnorePointer(
            child: Padding(
                padding:
                    EdgeInsets.only(top: largeDesktopText(context) ? 0 : 6),
                child: _levelWithTitle(context, _face(context, item))),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                IgnorePointer(
                  ignoring: !renaming,
                  child: ExcludeSemantics(excluding: !renaming, child: head),
                ),
                // The open chat has the real buttons on its page.
                if (!selected)
                  if (approval != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: ApprovalShort(
                        command: approval.command,
                        whole: approval.whole,
                        color: Desk.secondText,
                        gap: 8,
                        lines: 2,
                        inset: true,
                        footer: (ok) => _buttons(ask, canApprove: ok),
                      ),
                    )
                  else if (ask.act == DeskAct.decide) ...[
                    if (ask.detail case final asked?)
                      Text(asked,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: deskRowSecond(Desk.secondText)),
                    const SizedBox(height: 8),
                    _buttons(ask),
                  ] else
                    // What it asks, with its one button at the right of the
                    // same line, so the row takes two lines, not three.
                    Row(children: [
                      Expanded(
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: Text(ask.detail ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: deskRowSecond(Desk.secondText)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _button(
                            switch (ask.act) {
                              DeskAct.answer => 'Answer',
                              DeskAct.open => 'Open',
                              _ => 'Review',
                            },
                            onTap: _review),
                      ),
                    ]),
              ],
            ),
          ),
        ]),
      ),
    ]);
  }
}

/// A button on an amber card.
class DeskCardButton extends StatelessWidget {
  const DeskCardButton(this.label,
      {super.key, this.primary = false, required this.onTap});
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PageAction(child: _face(context));

  Widget _face(BuildContext context) => DeskPress(
        label: label,
        enabled: onTap != null,
        onTap: onTap ?? () {},
        builder: (context, state) => Opacity(
          opacity: onTap != null && state.hover ? 0.9 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
                color: onTap == null
                    ? AppColors.surface3
                    : primary
                        ? Desk.amber
                        : Desk.denyFill,
                borderRadius: BorderRadius.circular(Desk.buttonRadius(32))),
            foregroundDecoration: deskFocusRing(
                    state.focus, Desk.buttonRadius(32), outside: primary) ??
                Desk.buttonOutline(
                    Desk.buttonRadius(32), onTap != null && !primary),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(label,
                  style: sans(13.5,
                          color: onTap == null
                              ? AppColors.fg2
                              : primary
                                  ? Desk.amberInk
                                  : Desk.denyText)
                      .copyWith(fontWeight: FontWeight.w500)),
            ),
          ),
        ),
      );
}

/// A session under its agent in Agents: one compact line on a branch of a thin
/// tree that runs down from the agent's face.
class DeskBranchRow extends StatefulWidget {
  const DeskBranchRow({
    super.key,
    required DeskItem this.item,
    required this.last,
    required this.onOpen,
    this.onOpenNew,
    this.onMenu,
    this.selected = false,
    this.renameField,
    this.focusNode,
  })  : label = null,
        spoken = null;

  /// The branch that shows the rest of the agent's sessions.
  const DeskBranchRow.more({
    super.key,
    required String this.label,
    required String this.spoken,
    required this.onOpen,
  })  : item = null,
        last = true,
        onOpenNew = null,
        onMenu = null,
        selected = false,
        renameField = null,
        focusNode = null;

  final DeskItem? item;
  final String? label;
  final String? spoken;

  /// The last branch: the tree's line ends here.
  final bool last;
  final VoidCallback onOpen;
  final VoidCallback? onOpenNew;
  final void Function(Offset point)? onMenu;
  final bool selected;
  final Widget? renameField;
  final FocusNode? focusNode;

  /// Where the tree's line runs: under the agent's face.
  static const double trunk = 22;

  @override
  State<DeskBranchRow> createState() => _DeskBranchRowState();
}

class _DeskBranchRowState extends State<DeskBranchRow> {
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final selected = widget.selected;
    final large = largeDesktopText(context);
    final ink = selected
        ? Desk.onSelected
        : item == null
            ? Desk.secondText
            : item.settled
                ? Desk.secondText
                : (item.working || item.ask != null || item.unread)
                    ? Desk.listTitleStrong
                    : Desk.listTitle;
    final second = selected ? Desk.rowSelectedSecond : Desk.secondText;
    final title = item == null
        ? Text(widget.label!, style: deskRowSecond(Desk.secondText))
        : widget.renameField ??
            _TitleWithTag(
                title: Text(item.title,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13.5,
                        height: 18 / 13.5,
                        weight:
                            item.working || item.ask != null ? W.label : null,
                        color: ink)),
                ask: item.ask);
    final facts = item == null
        ? const <Widget>[]
        : [
            if (item.working) ...[
              DeskWorkingDot(color: selected ? Desk.onSelected : Desk.working),
              const SizedBox(width: 6),
            ],
            Text(item.unread ? item.unreadWords : deskItemAge(item),
                style: deskRowSecond(second)),
          ];
    return Stack(children: [
      Positioned.fill(
        child: CustomPaint(
            painter: _Branch(
                color: Desk.secondText.withValues(alpha: 0.4),
                last: widget.last)),
      ),
      Padding(
        padding: const EdgeInsets.only(left: DeskBranchRow.trunk + 12),
        child: Stack(children: [
          if (widget.renameField == null)
            Positioned.fill(
              child: DeskPress(
                label: widget.spoken ??
                    (item == null ? widget.label! : deskItemSpoken(item)),
                selected: item == null ? null : selected,
                focusNode: widget.focusNode,
                onTap: widget.onOpen,
                onMiddle: widget.onOpenNew,
                onMenu: widget.onMenu,
                builder: (context, state) => DeskRaised(
                  fill: selected
                      ? Desk.rowSelected
                      : state.hover
                          ? Desk.hoverFill
                          : Desk.hoverFill.fade(0),
                  edge: selected ? Desk.rowSelectedEdge : null,
                  shadow: const [],
                  focus: state.focus,
                ),
              ),
            ),
          IgnorePointer(
            ignoring: widget.renameField == null,
            child: ExcludeSemantics(
              excluding: widget.renameField == null,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: item == null ? 26 : 30),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(9, 4, 10, 4),
                  child: large
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                              title,
                              if (facts.isNotEmpty) Row(children: facts),
                            ])
                      : Row(children: [
                          Expanded(child: title),
                          if (facts.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            ...facts
                          ],
                        ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    ]);
  }
}

/// A line down from the agent, and a short one across to the branch.
class _Branch extends CustomPainter {
  _Branch({required this.color, required this.last});
  final Color color;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    const x = DeskBranchRow.trunk;
    final mid = size.height / 2;
    const r = 6.0;
    final path = Path()..moveTo(x, 0);
    if (last) {
      path
        ..lineTo(x, mid - r)
        ..quadraticBezierTo(x, mid, x + r, mid);
    } else {
      path.lineTo(x, size.height);
      path.moveTo(x, mid);
      path.lineTo(x + r, mid);
    }
    path.lineTo(x + 10, mid);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_Branch old) => old.color != color || old.last != last;
}

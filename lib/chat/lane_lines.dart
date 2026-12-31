import 'package:flutter/material.dart';

import '../desk/desk_status_row.dart' show DeskStatusInk;
import '../desk/reader/density.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// One lane's note in a transcript as a quiet line: the lane's icon and
/// name, a status word when it asked or failed, a dot, and the start of the
/// note cut at the edge. Pressing it shows the whole note under the line,
/// with a way into the lane.
class LaneNoteLine extends StatefulWidget {
  const LaneNoteLine({
    super.key,
    required this.icon,
    required this.name,
    required this.preview,
    required this.body,
    this.count = 1,
    this.asked = false,
    this.failed = false,
    this.status = '',
    this.onOpenLane,
    this.inFold = false,
  });

  final String icon;
  final String name;

  /// The start of the newest note, on one line.
  final String preview;

  /// The whole of it, shown when the line opens.
  final Widget body;
  final int count;
  final bool asked;
  final bool failed;

  /// Extra words after the status, such as how long it has waited.
  final String status;
  final VoidCallback? onOpenLane;

  /// Inside a fold of several lanes: it starts where the fold's words do.
  final bool inFold;

  @override
  State<LaneNoteLine> createState() => _LaneNoteLineState();
}

class _LaneNoteLineState extends State<LaneNoteLine> {
  bool _open = false;
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final g = TranscriptGrid.of(context);
    final size = kMobile ? 14.0 : 13.0;
    final style = sans(size, height: (kMobile ? 20 : 18) / size);
    final word = widget.failed
        ? 'Failed'
        : widget.asked
            ? 'Asked'
            : '';
    final ink = widget.failed ? DeskStatusInk.blocked : DeskStatusInk.needs;
    final lit = _hover || _focus;
    final line = Row(children: [
      SizedBox(
          width: _iconBox,
          child: Center(
              child: AppIcon(widget.icon,
                  size: kMobile ? 15 : 14,
                  color: lit ? AppColors.fg1 : AppColors.fg2))),
      const SizedBox(width: kInlineIconGap),
      // One run of words, cut at its end: the name always shows, the note
      // gives way.
      Expanded(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: widget.name,
                style: style.copyWith(
                    color: AppColors.fg1,
                    fontWeight: weightFor(FontWeight.w500))),
            if (word.isNotEmpty)
              TextSpan(text: '  $word', style: style.copyWith(color: ink)),
            for (final part in [
              if (widget.status.isNotEmpty) widget.status,
              if (widget.count > 1) '${widget.count} notes',
            ])
              TextSpan(
                  text: '  \u00b7  $part',
                  style: style.copyWith(color: AppColors.fg3)),
            if (widget.preview.isNotEmpty)
              TextSpan(
                  text: '  \u00b7  ${widget.preview}',
                  style: style.copyWith(
                      color: lit ? AppColors.fg1 : AppColors.fg2)),
          ]),
          key: const ValueKey('lane-line-words'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      const SizedBox(width: 6),
      DisclosureChevron(
          open: _open,
          down: true,
          size: 12,
          color: lit ? AppColors.fg1 : AppColors.fg3),
    ]);
    final spoken = [
      'Lane ${widget.name}',
      if (word.isNotEmpty) word,
      if (widget.count > 1) '${widget.count} notes',
      widget.preview,
    ].join(', ');
    void toggle() => setState(() => _open = !_open);
    final left = widget.inFold
        ? (kMobile ? _iconBox + kInlineIconGap : g.afterIcon)
        : (kMobile ? 0.0 : g.iconLeft);
    final press = Semantics(
      button: true,
      expanded: _open,
      label: spoken,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => toggle()),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toggle,
          child: Container(
            constraints: BoxConstraints(minHeight: kMobile ? kQuietPhoneRow : 20),
            // The focus ring sits 2 outside the icon, room allowing.
            margin: EdgeInsets.only(left: left < 2 ? 0 : left - 2),
            padding: EdgeInsets.only(left: left < 2 ? left : 2, right: 2),
            alignment: Alignment.centerLeft,
            decoration: _focus
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.accent, width: 1.5))
                : null,
            child: line,
          ),
        ),
      ),
    );
    return Column(
      key: const ValueKey('lane-line'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        press,
        if (_open)
          Padding(
            padding: EdgeInsets.fromLTRB(
                left + _iconBox + kInlineIconGap, 2, kMobile ? 14 : 0, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                widget.body,
                if (widget.onOpenLane != null) ...[
                  const SizedBox(height: 6),
                  TextLink('Open lane',
                      key: const ValueKey('lane-line-open'),
                      onTap: widget.onOpenLane!),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// The icon's box: the phone's notices use 20, the desktop grid 16.
double get _iconBox => kMobile ? 20 : 16;

/// A short text that opens something, underlined on hover.
class TextLink extends StatefulWidget {
  const TextLink(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  State<TextLink> createState() => _TextLinkState();
}

class _TextLinkState extends State<TextLink> {
  bool _lit = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _lit = v),
          onShowFocusHighlight: (v) => setState(() => _lit = v),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) => widget.onTap()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: kMobile ? 10 : 2),
              child: Text('${widget.label} \u2192',
                  style: sans(kMobile ? 14 : 12.5,
                          color: _lit ? AppColors.fg1 : AppColors.fg2)
                      .copyWith(
                          decoration: _lit
                              ? TextDecoration.underline
                              : TextDecoration.none)),
            ),
          ),
        ),
      );
}

/// Several lanes' notes in a row as one line, "5 updates from 4 lanes",
/// that opens in place to each lane's own line.
/// Quiet rows between two messages, folded into one line: what they add up
/// to, and a tap opens them in place. A failure among them shows in the
/// line's own words.
class LaneNotesFold extends StatefulWidget {
  const LaneNotesFold(
      {super.key,
      required this.summary,
      this.failed = 0,
      this.centred = false,
      required this.lines});
  final String summary;
  final int failed;

  /// In a chat, where its quiet lines sit in the middle, so does the fold.
  final bool centred;
  final List<Widget> lines;

  @override
  State<LaneNotesFold> createState() => _LaneNotesFoldState();
}

class _LaneNotesFoldState extends State<LaneNotesFold> {
  bool _open = false;
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final g = TranscriptGrid.of(context);
    // In a chat, the fold speaks as quietly as the lines it holds.
    final size = widget.centred ? (kMobile ? 13.0 : 12.0) : (kMobile ? 14.0 : 13.0);
    final style = sans(size, height: (kMobile ? 20 : 18) / size);
    final lit = _hover || _focus;
    final text = widget.summary;
    final failed = widget.failed > 0 ? '${widget.failed} failed' : '';
    final spoken = failed.isEmpty ? text : '$text, $failed';
    void toggle() => setState(() => _open = !_open);
    final left = widget.centred ? 0.0 : (kMobile ? 0.0 : g.iconLeft);
    return Column(
      key: const ValueKey('lane-fold'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: spoken,
          excludeSemantics: true,
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.click,
            onShowHoverHighlight: (v) => setState(() => _hover = v),
            onShowFocusHighlight: (v) => setState(() => _focus = v),
            actions: {
              ActivateIntent:
                  CallbackAction<ActivateIntent>(onInvoke: (_) => toggle()),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: toggle,
              child: Container(
                constraints: BoxConstraints(minHeight: kMobile ? kQuietPhoneRow : 20),
                margin: EdgeInsets.only(left: left < 2 ? 0 : left - 2),
                padding: EdgeInsets.only(left: left < 2 ? left : 2, right: 2),
                alignment: widget.centred
                    ? Alignment.center
                    : Alignment.centerLeft,
                decoration: _focus
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border:
                            Border.all(color: AppColors.accent, width: 1.5))
                    : null,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      width: _iconBox,
                      child: Center(
                          child: AppIcon('layers',
                              size: kMobile ? 15 : 14,
                              color: lit ? AppColors.fg1 : AppColors.fg2))),
                  const SizedBox(width: kInlineIconGap),
                  Flexible(
                    child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: text),
                          if (failed.isNotEmpty)
                            TextSpan(
                                text: '  \u00b7  $failed',
                                style: TextStyle(color: AppColors.danger)),
                        ]),
                        key: const ValueKey('lane-fold-words'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(
                            color: lit ? AppColors.fg1 : AppColors.fg2)),
                  ),
                  const SizedBox(width: 6),
                  DisclosureChevron(
                      open: _open,
                      down: true,
                      size: 12,
                      color: lit ? AppColors.fg1 : AppColors.fg3),
                ]),
              ),
            ),
          ),
        ),
        if (_open)
          for (final l in widget.lines)
            Padding(padding: const EdgeInsets.only(top: 2), child: l),
      ],
    );
  }
}


/// Tools inside a fold of quiet rows: a line like the others, with its
/// icon, how many tools ran and any that failed. Pressing it opens the
/// tools under it.
class FoldToolsLine extends StatefulWidget {
  const FoldToolsLine(
      {super.key,
      required this.tools,
      this.failed = 0,
      required this.open,
      required this.onTap});
  final int tools;
  final int failed;
  final bool open;
  final VoidCallback onTap;

  @override
  State<FoldToolsLine> createState() => _FoldToolsLineState();
}

class _FoldToolsLineState extends State<FoldToolsLine> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final g = TranscriptGrid.of(context);
    final size = kMobile ? 14.0 : 13.0;
    final style = sans(size, height: (kMobile ? 20 : 18) / size);
    final lit = _hover || _focus;
    final words = '${widget.tools} ${widget.tools == 1 ? 'tool' : 'tools'}';
    final failed = widget.failed > 0 ? '${widget.failed} failed' : '';
    // Inside a fold, as a lane's line is: under the fold's words.
    final left = kMobile ? _iconBox + kInlineIconGap : g.afterIcon;
    return Semantics(
      button: true,
      expanded: widget.open,
      label: failed.isEmpty ? words : '$words, $failed',
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
        },
        child: GestureDetector(
          key: const ValueKey('fold-tools-line'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            constraints:
                BoxConstraints(minHeight: kMobile ? kQuietPhoneRow : 20),
            margin: EdgeInsets.only(left: left - 2),
            padding: const EdgeInsets.only(left: 2, right: 2),
            alignment: Alignment.centerLeft,
            decoration: _focus
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.accent, width: 1.5))
                : null,
            child: Row(children: [
              SizedBox(
                  width: _iconBox,
                  child: Center(
                      child: AppIcon('terminal',
                          size: kMobile ? 15 : 14,
                          color: lit ? AppColors.fg1 : AppColors.fg2))),
              const SizedBox(width: kInlineIconGap),
              Flexible(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: words,
                        style: style.copyWith(
                            color: AppColors.fg1,
                            fontWeight: weightFor(FontWeight.w500))),
                    if (failed.isNotEmpty)
                      TextSpan(
                          text: '  \u00b7  $failed',
                          style: style.copyWith(color: AppColors.danger)),
                  ]),
                  key: const ValueKey('fold-tools-words'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              DisclosureChevron(
                  open: widget.open,
                  down: true,
                  size: 12,
                  color: lit ? AppColors.fg1 : AppColors.fg3),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Where two or more quiet rows stand one after another: the first one's
/// index, and the indexes of all of them. A row where [breaks] holds, such
/// as the first of a new day, starts a run of its own.
Map<int, List<int>> quietRuns(int count, bool Function(int i) quiet,
    {bool Function(int i)? breaks}) {
  final runs = <int, List<int>>{};
  List<int>? run;
  for (var i = 0; i < count; i++) {
    if (!quiet(i)) {
      run = null;
      continue;
    }
    if (run == null || (breaks?.call(i) ?? false)) {
      run = runs[i] = [];
    }
    run.add(i);
  }
  runs.removeWhere((_, r) => r.length < 2);
  return runs;
}

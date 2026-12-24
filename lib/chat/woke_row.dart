import 'package:flutter/material.dart';

import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk_tokens.dart';
import '../platform.dart';
import '../theme.dart';
import '../transcript_card.dart' show TranscriptCard;
import '../widgets.dart';
import 'brief_disclosure.dart' show CardMarkdownBody;
import 'event_line.dart';

final _uuid = RegExp(
    r'\s*[`(\[]?\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b[`)\]]?',
    caseSensitive: false);

/// A brief as a person reads it: no bold marks and no raw ids.
String wokeText(String raw) =>
    raw.replaceAll('**', '').replaceAll(_uuid, '').trim();

/// One line for a wake in a transcript, on the same grid as a tool row. What
/// it woke to shows once, when the line is opened.
class WokeRow extends StatefulWidget {
  const WokeRow(
      {super.key, required this.label, this.time = '', this.parts = const []});

  final String label;
  final String time;

  /// What it woke to. A null heading shows the text alone.
  final List<(String?, List<String>)> parts;

  @override
  State<WokeRow> createState() => _WokeRowState();
}

class _WokeRowState extends State<WokeRow> {
  static const _glyph = 14.0, _gap = 8.0, _bleed = 8.0;
  bool _open = false;

  Widget _event(List<(String?, List<String>)> parts) => EventLine(
        lead: AppIcon('clock', size: 14, color: Desk.time),
        words: [TextSpan(text: widget.label)],
        time: widget.time,
        body: parts.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, (label, list)) in parts.indexed) ...[
                    if (i > 0) const SizedBox(height: 8),
                    if (label != null)
                      Text(label,
                          style: eventInk(AppColors.fg1, weight: W.label)),
                    for (final text in list)
                      CardMarkdownBody(
                          body: text, blockSpacing: 8, style: eventBodyStyle),
                  ],
                ],
              ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final parts = [
      for (final (label, list) in widget.parts)
        if ([for (final s in list) if (wokeText(s) case final t when t.isNotEmpty) t]
            case final shown when shown.isNotEmpty)
          (label, shown)
    ];
    if (!kMobile) return _event(parts);
    const size = 13.0;
    final line = ConstrainedBox(
      constraints: BoxConstraints(minHeight: kMobile ? 48 : 30),
      child: Row(children: [
        SizedBox.square(
            dimension: _glyph,
            child: ExcludeSemantics(
                child: Center(
                    child: AppIcon('clock', size: 13, color: AppColors.fg3)))),
        const SizedBox(width: _gap),
        Expanded(
          child: Text(widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(size, height: 17 / 12, color: AppColors.fg2)),
        ),
        if (widget.time.isNotEmpty) ...[
          const SizedBox(width: 10),
          Text(widget.time, style: mono(11, color: AppColors.fg3)),
        ],
        const SizedBox(width: 4),
        // Kept when there is nothing to open, so times share an edge.
        SizedBox(
          width: 16,
          child: parts.isEmpty
              ? null
              : ExcludeSemantics(
                  child: Center(
                      child: DisclosureChevron(
                          open: _open, size: 12, color: AppColors.fg3))),
        ),
      ]),
    );
    if (parts.isEmpty) return line;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            expanded: _open,
            child: DeskPress(
              onTap: () => setState(() => _open = !_open),
              builder: (context, state) => Stack(
                clipBehavior: Clip.none,
                children: [
                  // Runs past both ends, so the text keeps the column's edges.
                  Positioned(
                    left: -_bleed,
                    right: -_bleed,
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: state.hover && !kMobile
                              ? Desk.yourFill
                              : null,
                          borderRadius: BorderRadius.circular(8)),
                      child: DecoratedBox(
                          decoration: deskFocusRing(state.focus, 8) ??
                              const BoxDecoration()),
                    ),
                  ),
                  line,
                ],
              ),
            ),
          ),
        ),
        Reveal(
          show: _open,
          child: Padding(
            padding: const EdgeInsets.only(left: _glyph + _gap, bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, (label, list)) in parts.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  if (label != null)
                    Text(label,
                        style: sans(TranscriptCard.metaSize,
                            weight: W.label, color: AppColors.fg3)),
                  for (final text in list)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: CardMarkdownBody(body: text),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

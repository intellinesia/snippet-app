import 'package:flutter/material.dart';

import 'fold_card.dart' show kCardRadius;
import '../components.dart' show Spinner;
import '../theme.dart';
import '../widgets.dart' show AppIcon, tapHaptic;

/// Variant C run/state card on the phone transcript: one family for every
/// session state. Compact: one row with the glyph, a one-line label and up to
/// two lines of detail (tap to read the rest); a single action sits at the
/// row's end, two sit on a short row under it. Buttons show a 32pt plate in
/// a 48pt target, so the card stays small without shrinking the target.
class TranscriptStateCard extends StatefulWidget {
  const TranscriptStateCard({
    super.key,
    required this.glyph,
    required this.title,
    this.glyphColor,
    this.detail,
    this.actions = const [],
  });

  /// clock = limit, play = resume, stop = stopped, alert-circle = error.
  final String glyph;
  final Color? glyphColor;
  final String title;
  final String? detail;
  final List<StateCardAction> actions;

  @override
  State<TranscriptStateCard> createState() => _TranscriptStateCardState();
}

class _TranscriptStateCardState extends State<TranscriptStateCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    assert(actions.where((a) => a.primary).length <= 1,
        'one primary action per state card');
    final d = widget.detail?.trim() ?? '';
    final inline = actions.length == 1;
    final below = actions.length > 1;
    final detailStyle = sans(13, height: 18 / 13, color: AppColors.fg2);
    // Long detail shows two lines; a tap reads the rest.
    final long = d.length > 90 || d.contains('\n');
    Widget detail = _open || !long
        ? SelectableText(d, style: detailStyle)
        : Text(d,
            maxLines: 2, overflow: TextOverflow.ellipsis, style: detailStyle);
    if (long) {
      detail = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _open = !_open),
        child: detail,
      );
    }
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          // Two lines before dots, so a long name still says what happened.
          child: Text(widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(14.5, height: 20 / 14.5, color: AppColors.fg1)),
        ),
        if (d.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 1), child: detail),
      ],
    );
    return AnimatedSize(
      duration: Motion.fast,
      curve: Motion.enter,
      alignment: Alignment.topCenter,
      child: Container(
        width: double.infinity,
        // With buttons under the text, their 48pt targets carry 8pt of air
        // above and below the plate, so the card's own bottom pad is small.
        padding: EdgeInsets.fromLTRB(12, inline ? 0 : 9, inline ? 2 : 12,
            below ? 1 : (inline ? 0 : 9)),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(kCardRadius),
          border: Border.all(color: AppColors.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // The glyph sits on the title's line; a single button is centred
            // on the whole text at the row's end.
            Row(children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: inline ? 9 : 0),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: AppIcon(widget.glyph,
                              size: 16,
                              color: widget.glyphColor ?? AppColors.fg2),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: text),
                      ]),
                ),
              ),
              if (inline) ...[const SizedBox(width: 6), actions.single],
            ]),
            if (below)
              Padding(
                padding: const EdgeInsets.only(top: 2, left: 22),
                // One row: a long label ends in dots before a button drops
                // to a line of its own.
                child: Row(children: [
                  for (final (i, a) in actions.indexed) ...[
                    if (i > 0) const SizedBox(width: 2),
                    if (a.primary) Flexible(child: a) else a,
                  ],
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

/// A state that asks nothing of you (a resume): one quiet line with its
/// glyph, and the explanation a tap away.
class TranscriptStateLine extends StatefulWidget {
  const TranscriptStateLine(
      {super.key, required this.glyph, required this.title, this.detail});
  final String glyph;
  final String title;
  final String? detail;

  @override
  State<TranscriptStateLine> createState() => _TranscriptStateLineState();
}

class _TranscriptStateLineState extends State<TranscriptStateLine> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.detail?.trim() ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: d.isEmpty ? null : () => setState(() => _open = !_open),
      child: AnimatedSize(
        duration: Motion.fast,
        curve: Motion.enter,
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                AppIcon(widget.glyph, size: 15, color: AppColors.fg3),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13.5, height: 18 / 13.5, color: AppColors.fg2)),
                ),
                if (d.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: Motion.fast,
                    child: AppIcon('chevron-right',
                        size: 13, color: AppColors.fg3),
                  ),
                ],
              ]),
              if (_open && d.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 23, top: 4),
                  child: SelectableText(d,
                      style: sans(13, height: 18 / 13, color: AppColors.fg3)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A 48pt target around a 32pt plate: tonal s3 for the one primary move,
/// bare text otherwise.
class StateCardAction extends StatelessWidget {
  const StateCardAction(this.label,
      {super.key, this.primary = false, this.busy = false, this.onTap});

  final String label;
  final bool primary;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final ink =
        enabled ? (primary ? AppColors.fg1 : AppColors.fg2) : AppColors.fg3;
    const shape = StadiumBorder();
    void tap() {
      tapHaptic();
      onTap!();
    }

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? tap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            widthFactor: 1,
            child: Material(
              color: primary ? AppColors.surface3 : Colors.transparent,
              shape: shape,
              child: InkWell(
                customBorder: shape,
                onTap: enabled ? tap : null,
                child: SizedBox(
                  height: 32,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: primary ? 14 : 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (busy) ...[
                        Spinner(size: 13, color: ink),
                        const SizedBox(width: 6),
                      ],
                      // A long profile name ends in dots, never past the card.
                      Flexible(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(13.5, color: ink)),
                      ),
                    ]),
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

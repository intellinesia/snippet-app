import 'package:flutter/material.dart';

import '../components.dart' show Spinner;
import '../theme.dart';
import '../widgets.dart' show AppIcon, tapHaptic;

/// Variant C run/state card on the phone transcript: one family for every
/// session state, on the agent bubble's surface (s2, hairline, r16). States
/// differ only by glyph, a one-line label and at most one primary action;
/// detail always shows inline, never in a second card or a sheet.
class TranscriptStateCard extends StatelessWidget {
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
  Widget build(BuildContext context) {
    assert(actions.where((a) => a.primary).length <= 1,
        'one primary action per state card');
    final d = detail?.trim() ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border2, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child:
                  AppIcon(glyph, size: 18, color: glyphColor ?? AppColors.fg2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(15,
                            height: 22 / 15,
                            weight: FontWeight.w500,
                            color: AppColors.fg1)),
                  ),
                  if (d.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      // fg2, not fg3: detail must hold AA on s2.
                      child: SelectableText(d,
                          style:
                              sans(14, height: 20 / 14, color: AppColors.fg2)),
                    ),
                ],
              ),
            ),
          ]),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 28),
              child: Wrap(spacing: 4, runSpacing: 8, children: actions),
            ),
        ],
      ),
    );
  }
}

/// A 48pt round-5 capsule: tonal s3 for the one primary move, bare text\n/// otherwise.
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
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(24));
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: primary ? AppColors.surface3 : Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: enabled
              ? () {
                  tapHaptic();
                  onTap!();
                }
              : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: primary ? 20 : 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (busy) ...[
                  Spinner(size: 14, color: ink),
                  const SizedBox(width: 8),
                ],
                Text(label,
                    style: sans(15, weight: FontWeight.w500, color: ink)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

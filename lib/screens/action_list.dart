import 'package:flutter/material.dart';

import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// A titled block of action rows, as in a session's or an agent's Actions.
class ActionGroup extends StatelessWidget {
  const ActionGroup(
      {super.key,
      required this.label,
      required this.rows,
      this.top,
      this.card = false});

  final String label;
  final List<Widget> rows;
  final double? top;

  /// Rows sit on one rounded surface, as in the session sheet.
  final bool card;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    if (kMobile && !card) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (label.isEmpty)
            SizedBox(height: top ?? S.s16)
          else
            Padding(
              padding: EdgeInsets.fromLTRB(S.s4, top ?? S.s24, S.s4, S.s2),
              child: Text(label.toUpperCase(), style: TS.overline()),
            ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Container(
                  height: 1,
                  margin: EdgeInsets.symmetric(horizontal: S.s4),
                  color: AppColors.line),
            rows[i],
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, S.s16, S.s4, S.s8),
          child: card
              ? Text(label, style: sans(13, color: AppColors.fg3))
              : Text(label.toUpperCase(), style: TS.overline()),
        ),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.md),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Container(height: 1, color: AppColors.border),
                rows[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.icon,
    required this.label,
    this.detail,
    this.value,
    this.expandable = false,
    this.open = false,
    this.danger = false,
    this.onTap,
    this.trailing,
    this.child,
    this.dense = false,
    this.sheet = false,
  });

  /// The session-sheet row: 44px, icon tile, 15/12 text.
  final bool dense;

  /// A phone sheet's action row, laid out like a sheet menu's: the icon on
  /// the sheet's edge in a 28 slot, the label 40 in, 15 over 13.
  final bool sheet;
  final String icon;
  final String label;
  final String? detail;
  final String? value;
  final bool expandable;
  final bool open;
  final bool danger;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Widget? child;

  /// The label's first line, in its own style at the reader's text size.
  double _line(BuildContext context) {
    final style = dense || (sheet && kMobile)
        ? sans(15, weight: W.label)
        : TS.rowTitle(AppColors.fg1);
    final p = TextPainter(
      text: TextSpan(text: 'Ag', style: style),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final h = p.height;
    p.dispose();
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    final value = this.value;
    final trailing = this.trailing;
    final child = this.child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          kind: PressKind.row,
          enabled: onTap != null,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap == null
                  ? null
                  : () {
                      tapHaptic();
                      onTap!();
                    },
              splashFactory: kMobile ? NoSplash.splashFactory : null,
              highlightColor: kMobile ? Colors.transparent : null,
              child: Container(
                constraints: BoxConstraints(
                    minHeight: dense ? M.minTarget : M.minTarget + 8),
                padding: EdgeInsets.symmetric(
                    horizontal: sheet && kMobile
                        ? 0
                        : dense
                            ? S.of(14)
                            : kMobile
                                ? S.s4
                                : S.of(14),
                    vertical: dense ? S.s8 : kMobile ? S.of(11) : 0),
                // With a line under the label, a bare icon stays on the
                // label's own line, not between the two lines.
                child: Row(
                    crossAxisAlignment: detail != null && !dense
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                  if (sheet && kMobile)
                    SizedBox(
                      width: 28,
                      height: detail != null ? _line(context) : null,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AppIcon(icon,
                            size: 20,
                            color:
                                danger ? AppColors.danger : AppColors.fg1),
                      ),
                    )
                  else if (dense)
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(R.of(9))),
                      alignment: Alignment.center,
                      child: AppIcon(icon, size: 16, color: AppColors.fg2),
                    )
                  else
                    SizedBox(
                      height: detail != null ? _line(context) : null,
                      child: Center(
                        child: AppIcon(icon,
                            size: kMobile ? 19 : 17,
                            color: danger ? AppColors.danger : AppColors.fg3),
                      ),
                    ),
                  SizedBox(width: dense || sheet ? 12 : kMobile ? 14 : 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label,
                            style: dense || (sheet && kMobile)
                                ? sans(15,
                                    weight: W.label,
                                    color: danger
                                        ? AppColors.danger
                                        : AppColors.fg1)
                                : TS.rowTitle(
                                    danger ? AppColors.danger : AppColors.fg1)),
                        if (detail != null) ...[
                          SizedBox(height: dense ? 0 : S.s2),
                          Text(detail,
                              maxLines: kMobile ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: dense
                                  ? sans(12, color: AppColors.fg3)
                                  : sheet && kMobile
                                      ? sans(13, color: AppColors.fg3)
                                      : TS.meta()),
                        ],
                      ],
                    ),
                  ),
                  if (value != null) ...[
                    SizedBox(width: S.s8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: Text(value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: TS.meta()),
                    ),
                  ],
                  SizedBox(width: S.s8),
                  if (trailing != null)
                    trailing
                  else if (expandable || (kMobile && onTap != null))
                    SizedBox(
                      height: detail != null && !dense ? _line(context) : null,
                      child: Center(
                        child: AppIcon(open ? 'chevron-down' : 'chevron-right',
                            size: 15, color: AppColors.fg3),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
        if (open && child != null)
          Padding(
            padding: kMobile
                ? EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.of(14))
                : EdgeInsets.fromLTRB(S.of(14), 0, S.of(14), S.of(14)),
            child: child,
          ),
      ],
    );
  }
}

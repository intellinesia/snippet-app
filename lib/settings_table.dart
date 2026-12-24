import 'package:flutter/material.dart';

import 'desktop_layout.dart' show SettingsChromeScope;
import 'settings_form.dart' show SettingsFlatTap;
import 'tap_detector.dart';
import 'theme.dart';
import 'widgets.dart';

/// One column of a desktop settings table: a header label and its share of
/// the width.
class SettingsColumnSpec {
  const SettingsColumnSpec(this.label, {this.flex = 1});
  final String label;
  final int flex;
}

/// One table row. The first cell reads as the row's name (fg1), the rest as
/// values (fg2). [tag] follows the name (for example "Active").
class SettingsTableRowData {
  const SettingsTableRowData({
    required this.cells,
    this.leading,
    this.onTap,
    this.tag,
    this.trailing,
    this.action,
    this.key,
    this.monoFirst = false,
    this.focusNode,
  });
  final List<String> cells;
  final Widget? leading;
  final VoidCallback? onTap;
  final Widget? tag;

  /// A quiet row action at the right edge (for example "Remove").
  final Widget? trailing;

  /// Takes the last column in place of the chevron (a row menu).
  final Widget? action;
  final Key? key;
  final bool monoFirst;
  final FocusNode? focusNode;
}

/// Desktop settings table (spec_settings D3): 28-high header in 11/500 fg3,
/// 32-high rows split by hairlines, a chevron on tappable rows and an
/// optional 12/400 fg3 footnote.
class SettingsTable extends StatelessWidget {
  const SettingsTable({
    super.key,
    required this.columns,
    required this.rows,
    this.empty,
    this.footnote,
    this.wrap,
  });
  final List<SettingsColumnSpec> columns;
  final List<SettingsTableRowData> rows;
  final String? empty;
  final String? footnote;

  /// Lets a caller decorate one row (deep-link target plate) by index.
  final Widget Function(int index, Widget row)? wrap;

  static const double _trail = 28;

  @override
  Widget build(BuildContext context) {
    final flat = SettingsChromeScope.flat(context);
    Widget line() => Container(
        height: 1, color: flat ? AppColors.border : AppColors.cardGap);
    final header = Container(
      constraints: const BoxConstraints(minHeight: 34),
      color:
          flat ? null : Color.lerp(AppColors.surface1, AppColors.panelBg, 0.5),
      padding: EdgeInsets.only(left: flat ? 0 : 16),
      child: Row(children: [
        for (var i = 0; i < columns.length; i++)
          Expanded(
            flex: columns[i].flex,
            child: Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : S.s8),
              child: Text(columns[i].label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(flat ? 13 : 12,
                      weight: W.label, color: AppColors.fg3)),
            ),
          ),
        const SizedBox(width: _trail + 8),
      ]),
    );
    final radius = BorderRadius.circular(R.lg);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: radius,
          ),
          child: ClipRRect(
            clipBehavior: flat ? Clip.none : Clip.antiAlias,
            borderRadius: radius,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                line(),
                if (rows.isEmpty && empty != null)
                  SizedBox(
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child:
                            Text(empty!, style: sans(13, color: AppColors.fg3)),
                      ),
                    ),
                  ),
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) line(),
                  wrap == null
                      ? _row(rows[i], flat)
                      : wrap!(i, _row(rows[i], flat)),
                ],
              ],
            ),
          ),
        ),
        if (footnote != null && footnote!.isNotEmpty)
          Padding(
            padding:
                EdgeInsets.only(top: S.s12, bottom: S.s16, left: flat ? 0 : 2),
            child: Text(footnote!,
                style: sans(flat ? 13 : 12.5,
                    weight: W.body, color: AppColors.fg3)),
          ),
      ],
    );
  }

  Widget _row(SettingsTableRowData r, bool flat) {
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: flat ? 44 : 48),
      child: Padding(
        padding: EdgeInsets.only(left: flat ? 0 : 16, right: flat ? 0 : 8),
        child: Row(children: [
          for (var i = 0; i < columns.length; i++)
            Expanded(
              flex: columns[i].flex,
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : S.s8, right: S.s8),
                child: Row(children: [
                  if (i == 0 && r.leading != null) ...[
                    r.leading!,
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      i < r.cells.length ? r.cells[i] : '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: i == 0
                          ? (r.monoFirst
                              ? mono(12.5, color: AppColors.fg1)
                              : sans(flat ? 14 : 13.5,
                                  weight: flat ? null : W.label,
                                  color: AppColors.fg1))
                          : sans(13, color: AppColors.fg2),
                    ),
                  ),
                  // The tag rides with the name so later columns stay aligned.
                  if (i == 0 && r.tag != null) ...[
                    SizedBox(width: S.s8),
                    r.tag!,
                  ],
                ]),
              ),
            ),
          if (r.trailing != null) r.trailing!,
          SizedBox(
            width: _trail,
            child: r.action ??
                (r.onTap == null
                    ? null
                    : Center(
                        child: AppIcon('chevron-right',
                            size: 14, color: AppColors.fg3))),
          ),
        ]),
      ),
    );
    if (r.onTap == null) return KeyedSubtree(key: r.key, child: content);
    if (flat) {
      return SettingsFlatTap(
          key: r.key,
          focusNode: r.focusNode,
          onTap: r.onTap!,
          child: content);
    }
    return _HoverRow(key: r.key, onTap: r.onTap!, child: content);
  }
}

class _HoverRow extends StatefulWidget {
  const _HoverRow({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: ColoredBox(
            color: _hover ? AppColors.hoverPlate : Colors.transparent,
            child: widget.child,
          ),
        ),
      );
}

/// Quiet "Active" tag for a table row: s3 chip, 11 fg2.
class SettingsTag extends StatelessWidget {
  const SettingsTag(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 20),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(label,
              style: sans(11.5, weight: W.label, color: AppColors.accent)),
        ),
      );
}

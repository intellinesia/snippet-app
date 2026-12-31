import 'desk/reader/density.dart';
import 'package:flutter/material.dart';

import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'tap_detector.dart';
import 'desk/desk_press.dart';
import 'desk_tokens.dart';
import 'screens/turn_changes_page.dart';

/// End-of-turn summary of what the turn changed on disk: one line, whatever
/// the count, that opens the full list of changes.
class TurnChangesCard extends StatefulWidget {
  const TurnChangesCard({
    super.key,
    required this.event,
    this.onOpenFile,
    this.onOpenAll,
  });

  final Map<String, dynamic> event;
  final void Function(String path)? onOpenFile;

  /// The whole list: its own page on phone, the panel beside the chat on
  /// desktop.
  final VoidCallback? onOpenAll;

  @override
  State<TurnChangesCard> createState() => _TurnChangesCardState();
}

class _TurnChangesCardState extends State<TurnChangesCard> {
  static int _n(dynamic v) => (v as num?)?.toInt() ?? 0;

  String get _status =>
      (widget.event['status'] ?? widget.event['state'] ?? '').toString();

  /// Desktop: the tight line on the transcript's grid, the size of a tool
  /// line. Any count, one file too, opens the list beside the chat.
  Widget _desktop(BuildContext context, {required int total}) {
    final e = widget.event;
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final count = '${groupDigits(total)} ${total == 1 ? 'file' : 'files'}';
    final title = reverting
        ? 'Reverting $count'
        : reverted
            ? 'Reverted $count'
            : '$count changed';
    final opens = !reverting && widget.onOpenAll != null;
    final rowHeight = kTightChat ? 20.0 : 28.0;
    Widget line(bool lit) => SizedBox(
          height: rowHeight,
          child: GridPad(
            padding: kTightChat
                ? EdgeInsets.only(left: TranscriptGrid.of(context).iconStart)
                : const EdgeInsets.fromLTRB(12, 0, 8, 0),
            child: Row(children: [
              SizedBox(
                width: 16,
                height: 16,
                child: Center(
                  child: reverting
                      ? Spinner(size: 13, color: AppColors.fg2)
                      : AppIcon(reverted ? 'undo' : 'file-diff',
                          size: kTightChat ? 12 : 14, color: AppColors.fg3),
                ),
              ),
              const SizedBox(width: kTightChat ? kInlineIconGap : 8),
              Flexible(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(kTightChat ? 12 : 13,
                        height: kTightChat ? 18 / 12 : 20 / 13,
                        color:
                            lit || reverting ? AppColors.fg1 : AppColors.fg2)),
              ),
              const SizedBox(width: 10),
              if (!reverted) TurnDelta(_n(e['add']), _n(e['del']), size: 12),
              if (opens) ...[
                const SizedBox(width: 4),
                AppIcon('chevron-right', size: 12, color: AppColors.fg3),
              ],
            ]),
          ),
        );
    return Padding(
      key: const ValueKey('turn-changes-line'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            opens
                ? DeskPress(
                    label: '$title, open the list',
                    onTap: widget.onOpenAll!,
                    builder: (context, state) => Align(
                        alignment: Alignment.centerLeft,
                        child: line(state.lit)),
                  )
                : Align(alignment: Alignment.centerLeft, child: line(false))
          ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    final files = [
      for (final f in (e['files'] as List? ?? const []))
        if (f is Map)
          (
            path: f['path']?.toString() ?? '',
            add: _n(f['add']),
            del: _n(f['del'])
          ),
    ];
    final total =
        _n(e['total_files']) > 0 ? _n(e['total_files']) : files.length;
    if (total == 0) return const SizedBox.shrink();
    if (!kMobile) return _desktop(context, total: total);
    return _phone(context, total: total);
  }

  /// Phone: one quiet line on the transcript's grid, like the work lines
  /// around it, with no box. Any count, one file too, opens the list.
  Widget _phone(BuildContext context, {required int total}) {
    final e = widget.event;
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final count = '${groupDigits(total)} ${total == 1 ? 'file' : 'files'}';
    final title = reverting
        ? 'Reverting $count'
        : reverted
            ? 'Reverted $count'
            : '$count changed';
    final opens = !reverting && widget.onOpenAll != null;
    final line = Row(children: [
      SizedBox(
        width: 15,
        child: Center(
          child: reverting
              ? Spinner(size: 13, color: AppColors.fg3)
              : AppIcon(reverted ? 'undo' : 'file-diff',
                  size: 15, color: AppColors.fg3),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(13.5, height: 18 / 13.5, color: AppColors.fg2)),
      ),
      const SizedBox(width: 8),
      if (!reverted) TurnDelta(_n(e['add']), _n(e['del']), size: 13),
      if (opens) ...[
        const SizedBox(width: 4),
        AppIcon('chevron-right', size: 13, color: AppColors.fg3),
      ],
    ]);
    return Padding(
      key: const ValueKey('turn-changes-line'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      // Sized to the line, wherever it is placed.
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: opens,
              label: opens ? '$title, open the list' : null,
              child: TapDetector(
                behavior: HitTestBehavior.opaque,
                onTap: opens ? widget.onOpenAll : null,
                child: ConstrainedBox(
                  // A thumb-sized target around the 18pt line.
                  constraints: const BoxConstraints(minHeight: 32),
                  child: Align(alignment: Alignment.centerLeft, child: line),
                ),
              ),
            )
          ]),
    );
  }
}

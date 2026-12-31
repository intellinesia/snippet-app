import 'desk/reader/density.dart';
import 'package:flutter/material.dart';

import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'tap_detector.dart';
import 'desk/desk_press.dart';
import 'desk_tokens.dart';
import 'screens/turn_changes_page.dart';

/// End-of-turn summary of what the turn changed on disk. One line until
/// tapped; each file opens, and the footer opens every change.
class TurnChangesCard extends StatefulWidget {
  const TurnChangesCard({
    super.key,
    required this.event,
    this.onOpenFile,
    this.onOpenChange,
    this.onOpenAll,
  });

  final Map<String, dynamic> event;
  final void Function(String path)? onOpenFile;

  /// Phone: one file's changes over the turn.
  final void Function(TurnFileChange file)? onOpenChange;

  /// Phone: the whole list, on its own page.
  final VoidCallback? onOpenAll;


  @override
  State<TurnChangesCard> createState() => _TurnChangesCardState();
}

class _TurnChangesCardState extends State<TurnChangesCard> {
  static int _n(dynamic v) => (v as num?)?.toInt() ?? 0;

  String get _status =>
      (widget.event['status'] ?? widget.event['state'] ?? '').toString();

  /// Desktop: the tight line on the transcript's grid, the size of a tool
  /// line. A few files sit under it; more open beside the chat.
  Widget _desktop(BuildContext context, {required int total}) {
    final e = widget.event;
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final files = turnChangeFiles(e);
    final count = '${groupDigits(total)} ${total == 1 ? 'file' : 'files'}';
    final title = reverting
        ? 'Reverting $count'
        : reverted
            ? 'Reverted $count'
            : '$count changed';
    final few = total <= _inline && files.length == total;
    final opens = !few && !reverting && widget.onOpenAll != null;
    final rowHeight = kTightChat ? 20.0 : 28.0;
    Widget line(bool lit) => SizedBox(
          height: rowHeight,
          child: Padding(
            padding: kTightChat
                ? const EdgeInsets.only(left: kGridIconLeft)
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
              const SizedBox(width: kTightChat ? kGridIconGap : 8),
              Flexible(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(kTightChat ? 12 : 13,
                        height: kTightChat ? 18 / 12 : 20 / 13,
                        color: lit || reverting
                            ? AppColors.fg1
                            : AppColors.fg2)),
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
        if (opens)
          DeskPress(
            label: '$title, open the list',
            onTap: widget.onOpenAll!,
            builder: (context, state) => Align(
                alignment: Alignment.centerLeft, child: line(state.lit)),
          )
        else
          Align(alignment: Alignment.centerLeft, child: line(false)),
        if (few)
          for (final f in files)
            Padding(
              // Each file's name where the line's words start.
              padding: EdgeInsets.only(
                  left: kTightChat ? kGridText - 6 : 36, top: 1),
              child: DeskPress(
                key: ValueKey('turn-change-${f.path}'),
                label: f.path,
                onTap: widget.onOpenChange == null
                    ? () => widget.onOpenFile?.call(f.path)
                    : () => widget.onOpenChange!(f),
                builder: (context, state) => Container(
                  height: kTightChat ? 22 : 24,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: state.lit ? Desk.hoverFill : null,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: f.name,
                              style: sans(12.5,
                                  color: f.status == 'deleted'
                                      ? AppColors.fg3
                                      : AppColors.fg1)),
                          if (turnFileNote(f) case final note?)
                            TextSpan(
                                text: '  ${note.toLowerCase()}',
                                style: sans(12, color: AppColors.fg3))
                          else if (f.folder.isNotEmpty)
                            TextSpan(
                                text: '  ${f.folder}',
                                style: sans(12, color: AppColors.fg3)),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TurnDelta(f.add, f.del, size: 12),
                  ]),
                ),
              ),
            ),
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

  /// Up to this many files show under the line, each a tap from its changes;
  /// more open on their own page.
  static const _inline = 3;

  /// Phone: one quiet line on the transcript's grid, like the work lines
  /// around it, with no box. A few files sit under it; more open a page.
  Widget _phone(BuildContext context, {required int total}) {
    final e = widget.event;
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final files = turnChangeFiles(e);
    final count = '${groupDigits(total)} ${total == 1 ? 'file' : 'files'}';
    final title = reverting
        ? 'Reverting $count'
        : reverted
            ? 'Reverted $count'
            : '$count changed';
    final few = total <= _inline && files.length == total;
    final opens = !few && !reverting;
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: opens ? widget.onOpenAll : null,
            child: ConstrainedBox(
              // A thumb-sized target around the 18pt line.
              constraints: const BoxConstraints(minHeight: 32),
              child: Align(alignment: Alignment.centerLeft, child: line),
            ),
          ),
          if (few)
            for (final f in files)
              TapDetector(
                key: ValueKey('turn-change-${f.path}'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.onOpenChange == null
                    ? null
                    : () => widget.onOpenChange!(f),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32),
                  child: Padding(
                    // Under the line's words, as a detail sits.
                    padding: const EdgeInsets.only(left: 23),
                    child: Row(children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(
                                text: f.name,
                                style: sans(13.5,
                                    color: f.status == 'deleted'
                                        ? AppColors.fg3
                                        : AppColors.fg1)),
                            if (turnFileNote(f) case final note?)
                              TextSpan(
                                  text: '  ${note.toLowerCase()}',
                                  style: sans(12.5, color: AppColors.fg3))
                            else if (f.folder.isNotEmpty)
                              TextSpan(
                                  text: '  ${f.folder}',
                                  style: sans(12.5, color: AppColors.fg3)),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      TurnDelta(f.add, f.del, size: 12.5),
                    ]),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

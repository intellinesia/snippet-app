import 'desk/reader/density.dart';
import 'package:flutter/material.dart';

import 'file_icons.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'chat/fold_card.dart';
import 'tap_detector.dart';
import 'screens/turn_changes_page.dart';

/// End-of-turn summary of what the turn changed on disk. One line until
/// tapped; each file opens, and the footer opens every change.
class TurnChangesCard extends StatefulWidget {
  const TurnChangesCard({
    super.key,
    required this.event,
    this.onOpenFile,
    this.onReview,
    this.onOpenChange,
    this.onOpenAll,
  });

  final Map<String, dynamic> event;
  final void Function(String path)? onOpenFile;

  /// Phone: one file's changes over the turn.
  final void Function(TurnFileChange file)? onOpenChange;

  /// Phone: the whole list, on its own page.
  final VoidCallback? onOpenAll;

  /// Opens the whole changes view (the Review changes button).
  final VoidCallback? onReview;

  @override
  State<TurnChangesCard> createState() => _TurnChangesCardState();
}

class _TurnChangesCardState extends State<TurnChangesCard> {
  bool _open = false;

  static int _n(dynamic v) => (v as num?)?.toInt() ?? 0;

  String get _status =>
      (widget.event['status'] ?? widget.event['state'] ?? '').toString();

  Widget _deskAction(BuildContext context) {
    return TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onReview,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('file-diff', size: 12.5, color: AppColors.fg1),
          const SizedBox(width: 6),
          Text('Review changes',
              style: sans(12, weight: W.label, color: AppColors.fg1)),
        ]),
      ),
    );
  }

  Widget _desktop(
    BuildContext context, {
    required List<({String path, int add, int del})> files,
    required int total,
    required int hidden,
  }) {
    final e = widget.event;
    final shown = _open ? files : files.take(3).toList();
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final title = reverting
        ? 'Reverting $total ${total == 1 ? 'file' : 'files'}'
        : reverted
            ? 'Reverted $total ${total == 1 ? 'file' : 'files'}'
            : '$total ${total == 1 ? 'file' : 'files'} changed';
    // Flat, like the work rows above it: the icon and words on their edges,
    // and the files open in under the words.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardRowPress(
          expanded: _open,
          onTap: () => setState(() => _open = !_open),
          child: SizedBox(
            height: kTightChat ? 20 : 28,
            child: Padding(
              // Tight: on the transcript's grid, the size of a tool line.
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
                Expanded(
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(kTightChat ? 12 : 13,
                          height: kTightChat ? 18 / 12 : 20 / 13,
                          color: reverting ? AppColors.fg1 : AppColors.fg2)),
                ),
                const SizedBox(width: 12),
                _Delta(_n(e['add']), _n(e['del']), size: 12, tint: !reverted),
                const SizedBox(width: 6),
                DisclosureChevron(
                    open: _open, down: true, size: 14, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
        Reveal(
          show: _open,
          child: Padding(
            // Tight: each file's icon on the header's icon line, its name
            // where "16 files changed" starts, its counts on the header's.
            padding: kTightChat
                ? const EdgeInsets.fromLTRB(kGridIconLeft, 1, 0, 4)
                : const EdgeInsets.fromLTRB(36, 2, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizeEase(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final f in shown)
                        TapDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onOpenFile == null
                              ? null
                              : () => widget.onOpenFile!(f.path),
                          child: SizedBox(
                            height: kTightChat ? 24 : 26,
                            child: Row(children: [
                              SizedBox(
                                width: 16,
                                child: Center(
                                    child: FileGlyph(f.path.split('/').last,
                                        size: kTightChat ? 13 : 14)),
                              ),
                              const SizedBox(
                                  width: kTightChat ? kGridIconGap : 8),
                              Expanded(
                                child: Text(f.path,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: sans(13,
                                        height: 20 / 13,
                                        color: AppColors.fg1)),
                              ),
                              const SizedBox(width: 12),
                              _Delta(f.add, f.del, size: 12, tint: !reverted),
                              // Under the arrow's column, so the counts line up.
                              const SizedBox(width: 20),
                            ]),
                          ),
                        ),
                    ],
                  ),
                ),
                if (hidden > 0 || files.length > shown.length)
                  Container(
                    height: 24,
                    padding: EdgeInsets.only(
                        left: kTightChat ? kGridText - kGridIconLeft : 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                          '${total - shown.length} more ${total - shown.length == 1 ? 'file' : 'files'}',
                          style: sans(12, color: AppColors.fg3)),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(
                      top: 6, left: kTightChat ? kGridText - kGridIconLeft : 0),
                  child: Row(children: [
                    if (reverted)
                      Text('Reverted', style: sans(12, color: AppColors.fg3))
                    else if (reverting)
                      Text('Reverting', style: sans(12, color: AppColors.fg2)),
                    const Spacer(),
                    _deskAction(context),
                  ]),
                ),
              ],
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
    final hidden = total - files.length;
    if (!kMobile) {
      return _desktop(context, files: files, total: total, hidden: hidden);
    }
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

class _Delta extends StatelessWidget {
  const _Delta(this.add, this.del,
      {required this.size, this.tint = false});

  /// The theme's diff colours.
  final bool tint;

  final int add;
  final int del;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (add > 0)
        Text('+$add',
            style: kMobile
                ? sans(size,
                    color: tint ? AppColors.diffAddFg : AppColors.fg1,
                    tabular: true)
                : tint
                    ? sans(size, color: AppColors.diffAddFg, tabular: true)
                    : mono(size, color: AppColors.fg2)),
      if (add > 0 && del > 0) SizedBox(width: S.s6),
      if (del > 0)
        Text('−$del',
            style: kMobile
                ? sans(size,
                    color: tint ? AppColors.diffDelFg : AppColors.fg2,
                    tabular: true)
                : tint
                    ? sans(size, color: AppColors.diffDelFg, tabular: true)
                    : mono(size, color: AppColors.fg3)),
    ]);
  }
}

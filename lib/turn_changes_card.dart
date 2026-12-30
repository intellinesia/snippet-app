import 'desk/reader/density.dart';
import 'package:flutter/material.dart';

import 'file_icons.dart';
import 'mobile_kit/tokens.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'chat/fold_card.dart';
import 'tap_detector.dart';

/// End-of-turn summary of what the turn changed on disk. One line until
/// tapped; each file opens, and the footer opens every change.
class TurnChangesCard extends StatefulWidget {
  const TurnChangesCard({
    super.key,
    required this.event,
    this.onOpenFile,
    this.onReview,
  });

  final Map<String, dynamic> event;
  final void Function(String path)? onOpenFile;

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
    // v19 TC-09: the collapsed entry is the row itself. Opening it reveals
    // per-file rows; there is no full-width review CTA on phone.
    final status = _status;
    final reverting = status == 'reverting';
    final reverted = status == 'reverted';
    final title = reverting
        ? 'Reverting $total ${total == 1 ? 'file' : 'files'}'
        : reverted
            ? 'Reverted $total ${total == 1 ? 'file' : 'files'}'
            : '$total ${total == 1 ? 'file' : 'files'} changed';
    final names = files.take(2).map((f) => f.path.split('/').last).join(', ');
    final more = total - (files.length < 2 ? files.length : 2);
    final fileLine = [names, if (more > 0) 'and $more more']
        .where((x) => x.isNotEmpty)
        .join(' ');
    final hair = Container(
        height: 0.5,
        margin: const EdgeInsets.only(left: 52),
        color: MK.hairline);

    Widget action(String label, VoidCallback? onTap) {
      return TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surface3,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(label,
                style: sans(14, weight: W.label, color: AppColors.fg1)),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s6),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          // The phone transcript sits on surface1, so the card steps up one.
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(kCardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardRowPress(
              expanded: _open,
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                  child: Row(children: [
                    SizedBox(
                      width: 24,
                      child: Center(
                        child: reverting
                            ? Spinner(size: 16, color: AppColors.fg2)
                            : AppIcon(reverted ? 'check' : 'file-diff',
                                size: 20, color: AppColors.fg2),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(15.5,
                                  weight: W.label, color: AppColors.fg1)),
                          if (fileLine.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(fileLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(13, color: AppColors.fg3)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _Delta(_n(e['add']), _n(e['del']), size: 13.5, tint: true),
                    const SizedBox(width: 10),
                    DisclosureChevron(
                        open: _open,
                        down: true,
                        size: 16,
                        color: AppColors.fg3),
                  ]),
                ),
              ),
          ),
          Reveal(
            show: _open,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(height: 0.5, color: MK.hairline),
                for (var i = 0; i < files.length; i++) ...[
                  if (i > 0) hair,
                  _PhoneFileRow(
                    path: files[i].path,
                    add: files[i].add,
                    del: files[i].del,
                    onTap: widget.onOpenFile == null
                        ? null
                        : () => widget.onOpenFile!(files[i].path),
                  ),
                ],
                if (hidden > 0) ...[
                  hair,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(52, 0, 16, 0),
                    child: SizedBox(
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                            '$hidden more ${hidden == 1 ? 'file' : 'files'}',
                            style: sans(13, color: AppColors.fg3)),
                      ),
                    ),
                  ),
                ],
                Container(height: 0.5, color: MK.hairline),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
                  child: Row(children: [
                    if (reverting)
                      Text('Reverting', style: sans(13, color: AppColors.fg2))
                    else if (reverted)
                      Text('Reverted', style: sans(13, color: AppColors.fg3)),
                    const Spacer(),
                    if (!reverting) action('Review changes', widget.onReview),
                  ]),
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// One changed file on phone: name over its folder, deltas trailing.
class _PhoneFileRow extends StatelessWidget {
  const _PhoneFileRow(
      {required this.path, required this.add, required this.del, this.onTap});
  final String path;
  final int add;
  final int del;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cut = path.lastIndexOf('/');
    final name = cut < 0 ? path : path.substring(cut + 1);
    final dir = cut <= 0 ? '' : path.substring(0, cut);
    return TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
          child: Row(children: [
            SizedBox(
                width: 24, child: Center(child: FileGlyph(name, size: 18))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(13.5, color: AppColors.fg1)),
                  if (dir.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(dir,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: mono(11.5, color: AppColors.fg3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            _Delta(add, del, size: 13, tint: true),
          ]),
        ),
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

import 'package:flutter/material.dart';

import '../api.dart';
import '../file_icons.dart';
import '../mobile_kit/search.dart';
import '../mobile_kit/tokens.dart';
import '../motion_routes.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import 'git.dart';

/// One file a turn changed, as the daemon's `turn_changes` event lists it.
@immutable
class TurnFileChange {
  const TurnFileChange(
      {required this.path,
      this.add = 0,
      this.del = 0,
      this.status = '',
      this.from});
  final String path;
  final int add;
  final int del;

  /// added, deleted, renamed, or empty for a changed file.
  final String status;

  /// A renamed file's old path.
  final String? from;

  String get name {
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  String get folder {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '' : path.substring(0, i);
  }

  static TurnFileChange? fromJson(Object? j) {
    if (j is! Map) return null;
    final path = j['path']?.toString() ?? '';
    if (path.isEmpty) return null;
    return TurnFileChange(
      path: path,
      add: (j['add'] as num?)?.toInt() ?? 0,
      del: (j['del'] as num?)?.toInt() ?? 0,
      status: j['status']?.toString() ?? '',
      from: j['from']?.toString(),
    );
  }
}

/// Every file a `turn_changes` event lists: the biggest few, then the rest a
/// newer daemon sends in `more`.
List<TurnFileChange> turnChangeFiles(Map<String, dynamic> event) => [
      for (final key in const ['files', 'more'])
        for (final f in (event[key] as List? ?? const []))
          if (TurnFileChange.fromJson(f) case final c?) c,
    ];

/// 96603 as "96,603": a count you read at a glance.
String groupDigits(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// What a row says under its name for a file that wasn't simply changed.
String? turnFileNote(TurnFileChange f) => switch (f.status) {
      'added' => 'New file',
      'deleted' => 'Deleted',
      'renamed' => f.from == null || f.from!.isEmpty
          ? 'Renamed'
          : 'Renamed from ${f.from}',
      _ => null,
    };

/// Opens one file's changes over the turn: its diff while the daemon still
/// keeps the turn's snapshots, otherwise the file itself.
void openTurnFileChange(
  BuildContext context, {
  required DaemonClient client,
  required String session,
  required Map<String, dynamic> event,
  required TurnFileChange file,
  required void Function(String path) onOpenFile,
}) {
  final from = event['from']?.toString() ?? '';
  final to = event['to']?.toString() ?? '';
  if (from.isEmpty || to.isEmpty) {
    if (file.status == 'deleted') {
      toast(context, '${file.name} was deleted');
      return;
    }
    onOpenFile(file.path);
    return;
  }
  Navigator.push(
    context,
    AppPageRoute<void>(
      builder: (_) => GitFileDiffView(
        key: ValueKey('turn-diff-${file.path}'),
        client: client,
        sessionId: session,
        file: file.path,
        staged: false,
        untracked: false,
        load: () => client.turnDiff(session,
            from: from, to: to, path: file.path, old: file.from),
      ),
    ),
  );
}

/// The whole list of what a turn changed, grouped by folder, with search.
void openTurnChanges(
  BuildContext context, {
  required Map<String, dynamic> event,
  required void Function(TurnFileChange file) onOpenFile,
}) {
  Navigator.push(
    context,
    AppPageRoute<void>(
      builder: (_) => TurnChangesPage(event: event, onOpenFile: onOpenFile),
    ),
  );
}

class TurnChangesPage extends StatefulWidget {
  const TurnChangesPage(
      {super.key, required this.event, required this.onOpenFile});
  final Map<String, dynamic> event;
  final void Function(TurnFileChange file) onOpenFile;

  @override
  State<TurnChangesPage> createState() => _TurnChangesPageState();
}

/// A folder's name above its files, or one file.
sealed class _Item {}

class _Folder extends _Item {
  _Folder(this.path, this.count);
  final String path;
  final int count;
}

class _File extends _Item {
  _File(this.file, {required this.last});
  final TurnFileChange file;
  final bool last;
}

class _TurnChangesPageState extends State<TurnChangesPage> {
  final _search = TextEditingController();
  late final List<TurnFileChange> _files = turnChangeFiles(widget.event);
  String _query = '';

  /// Search past this many files.
  static const _searchFrom = 8;

  int get _total {
    final n = (widget.event['total_files'] as num?)?.toInt() ?? 0;
    return n > 0 ? n : _files.length;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_Item> _items() {
    final q = _query.trim().toLowerCase();
    final shown = q.isEmpty
        ? _files
        : [
            for (final f in _files)
              if (f.path.toLowerCase().contains(q) ||
                  (f.from?.toLowerCase().contains(q) ?? false))
                f
          ];
    final byFolder = <String, List<TurnFileChange>>{};
    for (final f in shown) {
      byFolder.putIfAbsent(f.folder, () => []).add(f);
    }
    final folders = byFolder.keys.toList()..sort();
    return [
      for (final d in folders) ...[
        _Folder(d, byFolder[d]!.length),
        for (final (i, f) in (byFolder[d]!
              ..sort((a, b) => a.name.compareTo(b.name)))
            .indexed)
          _File(f, last: i == byFolder[d]!.length - 1),
      ]
    ];
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final e = widget.event;
    final add = (e['add'] as num?)?.toInt() ?? 0;
    final del = (e['del'] as num?)?.toInt() ?? 0;
    final items = _items();
    final unlisted = _total - _files.length;
    final title = '${groupDigits(_total)} ${_total == 1 ? 'file' : 'files'} changed';
    return Scaffold(
      backgroundColor: AppColors.pageCanvas,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          SnAppBar(
            title: title,
            subtitle: [
              if (add > 0) '+${groupDigits(add)}',
              if (del > 0) '\u2212${groupDigits(del)}',
            ].join('  '),
            bordered: false,
            background: AppColors.pageCanvas,
            onBack: () => Navigator.pop(context),
          ),
          if (_files.length > _searchFrom)
            Padding(
              padding: EdgeInsets.fromLTRB(MK.edge, 4, MK.edge, 8),
              child: MkSearchInput(
                key: const ValueKey('turn-changes-search'),
                controller: _search,
                hint: 'Search files',
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Expanded(
            child: CustomScrollView(
              key: const ValueKey('turn-changes-list'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (items.isEmpty && _query.trim().isNotEmpty)
                  SliverToBoxAdapter(child: MkSearchNoResults(_query))
                else
                  // Rows are built as they scroll into view, so a turn of
                  // two thousand files opens as fast as one of ten.
                  SliverList.builder(
                    itemCount: items.length,
                    itemBuilder: (context, i) => switch (items[i]) {
                      _Folder f => _FolderHead(f.path, f.count),
                      _File f => _FileRow(
                          f.file,
                          last: f.last,
                          onTap: () => widget.onOpenFile(f.file),
                        ),
                    },
                  ),
                if (unlisted > 0 && _query.trim().isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      key: const ValueKey('turn-changes-unlisted'),
                      padding: EdgeInsets.fromLTRB(MK.edge + 4, 16, MK.edge, 0),
                      child: Text(
                          '${groupDigits(unlisted)} smaller ${unlisted == 1 ? 'change isn\u2019t' : 'changes aren\u2019t'} listed. '
                          'A newer Snippet on your computer lists every file.',
                          style: sans(13.5, height: 1.4, color: AppColors.fg3)),
                    ),
                  ),
                SliverToBoxAdapter(
                    child: SizedBox(
                        height: MediaQuery.paddingOf(context).bottom + 24)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

class _FolderHead extends StatelessWidget {
  const _FolderHead(this.path, this.count);
  final String path;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(MK.edge + 4, 18, MK.edge + 4, 6),
      child: Row(children: [
        Expanded(
          // A deep folder keeps its end, where its own name is.
          child: Text(path.isEmpty ? 'Top folder' : path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: mono(12.5, color: AppColors.fg3)),
        ),
        const SizedBox(width: 12),
        Text(groupDigits(count),
            style: sans(12.5, color: AppColors.fg3, tabular: true)),
      ]),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.file, {required this.last, required this.onTap});
  final TurnFileChange file;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final note = turnFileNote(file);
    final gone = file.status == 'deleted';
    return TapDetector(
      key: ValueKey('turn-file-${file.path}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: note == null ? 48 : 58),
        child: Padding(
          padding: EdgeInsets.fromLTRB(MK.edge + 4, 8, MK.edge + 4, 8),
          child: Row(children: [
            SizedBox(
                width: 22,
                child: Center(
                    child: Opacity(
                        opacity: gone ? 0.5 : 1,
                        child: FileGlyph(file.name, size: 17)))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(15,
                          color: gone ? AppColors.fg3 : AppColors.fg1)),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13, color: AppColors.fg3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            TurnDelta(file.add, file.del, size: 13.5),
          ]),
        ),
      ),
    );
  }
}

/// +add −del in the theme's diff colours, big numbers grouped.
class TurnDelta extends StatelessWidget {
  const TurnDelta(this.add, this.del, {super.key, required this.size});
  final int add;
  final int del;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (add > 0)
        Text('+${groupDigits(add)}',
            style: sans(size, color: AppColors.diffAddFg, tabular: true)),
      if (add > 0 && del > 0) const SizedBox(width: 6),
      if (del > 0)
        Text('\u2212${groupDigits(del)}',
            style: sans(size, color: AppColors.diffDelFg, tabular: true)),
    ]);
  }
}

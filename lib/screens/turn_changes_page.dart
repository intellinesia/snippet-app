import 'package:flutter/material.dart';

import '../api.dart';
import '../file_icons.dart';
import '../desk/desk_press.dart';
import '../desk_tokens.dart';
import '../desk/panels/panel_parts.dart';
import '../mobile_kit.dart';
import '../motion_routes.dart';
import '../platform.dart';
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

/// The phone page of a turn's files, in the Settings shell: back arrow,
/// title, the totals and search at the right, and the files on the sheet.
class TurnChangesPage extends StatefulWidget {
  const TurnChangesPage(
      {super.key, required this.event, required this.onOpenFile});
  final Map<String, dynamic> event;
  final void Function(TurnFileChange file) onOpenFile;

  @override
  State<TurnChangesPage> createState() => _TurnChangesPageState();
}

class _TurnChangesPageState extends State<TurnChangesPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'turn-changes-search');
  late List<TurnFileChange> _files = turnChangeFiles(widget.event);
  bool _searchOpen = false;
  String _query = '';

  @override
  void didUpdateWidget(TurnChangesPage old) {
    super.didUpdateWidget(old);
    if (!identical(old.event, widget.event)) {
      _files = turnChangeFiles(widget.event);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _search.clear();
        _query = '';
      }
    });
    if (!_searchOpen) _searchFocus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final add = (widget.event['add'] as num?)?.toInt() ?? 0;
    final del = (widget.event['del'] as num?)?.toInt() ?? 0;
    final n = (widget.event['total_files'] as num?)?.toInt() ?? 0;
    final unlisted = (n > 0 ? n : _files.length) - _files.length;
    return PopScope(
      // Back closes search first, as on Settings.
      canPop: !_searchOpen,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _searchOpen) _toggleSearch();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: MkPage(
          title: turnChangesTitle(widget.event),
          onBack: () => Navigator.maybePop(context),
          compact: true,
          sheet: true,
          bottomClearance: false,
          headerTrailing: Row(mainAxisSize: MainAxisSize.min, children: [
            // The totals, small, beside search: the bar stays Settings' height.
            if (!_searchOpen && (add > 0 || del > 0))
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: TurnDelta(add, del,
                    key: const ValueKey('turn-changes-totals'), size: 13),
              ),
            MkActionCluster(actions: [
              MkAction(_searchOpen ? 'x' : 'search',
                  _searchOpen ? 'Close search' : 'Search files', _toggleSearch),
            ]),
          ]),
          filters: _searchOpen
              ? Builder(
                  builder: (context) => MkSheetSearch(
                    fieldKey: const ValueKey('turn-changes-search'),
                    controller: _search,
                    focusNode: _searchFocus,
                    hint: 'Search files',
                    onChanged: (v) => setState(() => _query = v),
                  ),
                )
              : null,
          slivers: turnChangesSlivers(context,
              files: _files,
              query: _query,
              unlisted: unlisted,
              side: _side,
              onOpenFile: widget.onOpenFile),
        ),
      ),
    );
  }
}

/// On the phone's sheet: the edge Settings sets its group names on, so the
/// folder names and the file icons start where its names start.
const double _side = 24;

/// How many files a turn changed, as the list's title says it.
String turnChangesTitle(Map<String, dynamic> event) {
  final listed = turnChangeFiles(event).length;
  final n = (event['total_files'] as num?)?.toInt() ?? 0;
  final total = n > 0 ? n : listed;
  return '${groupDigits(total)} ${total == 1 ? 'file' : 'files'} changed';
}

/// Every file a turn changed, grouped by folder, with search: the phone's
/// page and the desktop's side panel both show this.
class TurnChangesList extends StatefulWidget {
  const TurnChangesList(
      {super.key, required this.event, required this.onOpenFile});
  final Map<String, dynamic> event;
  final void Function(TurnFileChange file) onOpenFile;

  @override
  State<TurnChangesList> createState() => _TurnChangesListState();
}

/// A folder's name above its files, or one file.
sealed class _Item {}

class _Folder extends _Item {
  _Folder(this.path, this.count);
  final String path;
  final int count;
}

class _File extends _Item {
  _File(this.file);
  final TurnFileChange file;
}

class _TurnChangesListState extends State<TurnChangesList> {
  final _search = TextEditingController();
  late List<TurnFileChange> _files = turnChangeFiles(widget.event);
  String _query = '';

  /// Search past this many files.
  static const _searchFrom = 8;

  int get _total {
    final n = (widget.event['total_files'] as num?)?.toInt() ?? 0;
    return n > 0 ? n : _files.length;
  }

  @override
  void didUpdateWidget(TurnChangesList old) {
    super.didUpdateWidget(old);
    if (!identical(old.event, widget.event)) {
      _files = turnChangeFiles(widget.event);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final desk = !kMobile;
    final unlisted = _total - _files.length;
    final side = desk ? kPanelSide : MK.edge + 4;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_files.length > _searchFrom)
        Padding(
          padding: desk
              ? const EdgeInsets.fromLTRB(kPanelRowSide, 2, kPanelRowSide, 6)
              : EdgeInsets.fromLTRB(MK.edge, 4, MK.edge, 8),
          child: desk
              ? DeskPanelSearch(
                  key: const ValueKey('turn-changes-search'),
                  controller: _search,
                  hint: 'Search files',
                  onChanged: (v) => setState(() => _query = v),
                )
              : MkSearchInput(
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
          slivers: turnChangesSlivers(context,
              files: _files,
              query: _query,
              unlisted: unlisted,
              side: side,
              onOpenFile: widget.onOpenFile),
        ),
      ),
    ]);
  }
}


/// The files a turn changed that match [query], each folder's name above
/// its files.
List<_Item> _turnItems(List<TurnFileChange> files, String query) {
  final q = query.trim().toLowerCase();
  final shown = q.isEmpty
      ? files
      : [
          for (final f in files)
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
      for (final f in byFolder[d]!..sort((a, b) => a.name.compareTo(b.name)))
        _File(f),
    ]
  ];
}

/// The list of a turn's files, for the phone's page and the desktop's panel.
List<Widget> turnChangesSlivers(
  BuildContext context, {
  required List<TurnFileChange> files,
  required String query,
  required int unlisted,
  required double side,
  required void Function(TurnFileChange file) onOpenFile,
}) {
  final desk = !kMobile;
  final items = _turnItems(files, query);
  return [
    if (items.isEmpty && query.trim().isNotEmpty)
      SliverToBoxAdapter(
          child: MkSearchNoResults(query,
              padding: EdgeInsets.symmetric(horizontal: side, vertical: 14)))
    else
      // Rows are built as they scroll into view, so a turn of two thousand
      // files opens as fast as one of ten.
      SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, i) => switch (items[i]) {
          _Folder f => _FolderHead(f.path, f.count, side: side),
          _File f => desk
              ? _DeskFileRow(f.file, onTap: () => onOpenFile(f.file))
              : _FileRow(f.file, side: side, onTap: () => onOpenFile(f.file)),
        },
      ),
    if (unlisted > 0 && query.trim().isEmpty)
      SliverToBoxAdapter(
        child: Padding(
          key: const ValueKey('turn-changes-unlisted'),
          padding: EdgeInsets.fromLTRB(side, 16, side, 0),
          child: Text(
              '${groupDigits(unlisted)} smaller ${unlisted == 1 ? 'change isn\u2019t' : 'changes aren\u2019t'} listed. '
              'A newer Snippet on your computer lists every file.',
              style: desk
                  ? panelText(color: AppColors.fg3)
                  : sans(13.5, height: 1.4, color: AppColors.fg3)),
        ),
      ),
    SliverToBoxAdapter(
        child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24)),
  ];
}

class _FolderHead extends StatelessWidget {
  const _FolderHead(this.path, this.count, {required this.side});
  final String path;
  final int count;
  final double side;

  @override
  Widget build(BuildContext context) {
    final desk = !kMobile;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, desk ? 14 : 18, side, desk ? 4 : 6),
      child: Row(children: [
        Expanded(
          // A deep folder keeps its end, where its own name is.
          child: Text(path.isEmpty ? 'Top folder' : path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: mono(desk ? 11.5 : 12.5, color: AppColors.fg3)),
        ),
        const SizedBox(width: 12),
        Text(groupDigits(count),
            style: sans(desk ? 12 : 12.5, color: AppColors.fg3, tabular: true)),
      ]),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.file, {required this.onTap, required this.side});
  final TurnFileChange file;
  final double side;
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
          padding: EdgeInsets.fromLTRB(side, 8, side, 8),
          child: Row(children: [
            // The icon starts on the folder name's edge.
            Opacity(
                opacity: gone ? 0.5 : 1,
                child: FileGlyph(file.name, size: 17)),
            const SizedBox(width: 14),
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

/// A file in the desktop panel: one line, its name then why it's notable, the
/// counts on the right; it lights on hover and focus, and Enter opens it.
class _DeskFileRow extends StatelessWidget {
  const _DeskFileRow(this.file, {required this.onTap});
  final TurnFileChange file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final note = turnFileNote(file);
    final gone = file.status == 'deleted';
    return Padding(
      // The hover fill reaches past the text, which starts where the panel's
      // other words do.
      padding: const EdgeInsets.symmetric(horizontal: kPanelRowSide),
      child: DeskPress(
        key: ValueKey('turn-file-${file.path}'),
        label: file.path,
        onTap: onTap,
        builder: (context, state) => Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: kPanelBleed),
          decoration: BoxDecoration(
            color: state.lit ? Desk.hoverFill : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(children: [
            SizedBox(
                width: 16,
                child: Center(
                    child: Opacity(
                        opacity: gone ? 0.5 : 1,
                        child: FileGlyph(file.name, size: 14)))),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: file.name,
                      style: panelText(
                          color: gone ? AppColors.fg3 : AppColors.fg1)),
                  if (note != null)
                    TextSpan(
                        text: '  $note',
                        style: panelText(color: AppColors.fg3)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 10),
            TurnDelta(file.add, file.del, size: 12),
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

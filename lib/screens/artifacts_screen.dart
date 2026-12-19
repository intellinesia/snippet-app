import 'dart:async';

import 'package:flutter/material.dart';

import '../motion_routes.dart';
import '../toast_avoid.dart';
import 'mobile_home/collapsing_root.dart';
import '../api.dart';
import '../canvas/artifact_cards.dart';
import '../canvas/artifact_link_card.dart';
import '../canvas/canvas_models.dart' show formatCanvasRelativeTime;
import '../canvas/canvas_nav.dart';
import '../media_views.dart' show DaemonScope;
import '../panel.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../mobile_kit.dart';
import 'artifact_viewer.dart' show ArtifactViewer;
import 'artifacts_home.dart';
import 'tasks/task_common.dart' show TaskEmptyNote;
import 'sessions_inbox.dart' show InboxFilterChip;
import 'package:flutter/services.dart' show LogicalKeyboardKey, KeyDownEvent;
import '../app_activity.dart';

/// Opens the one Artifacts list: a main-area shell tab on desktop, a page on
/// phone.
void openArtifactsList(BuildContext c) {
  final daemon = DaemonScope.maybeOf(c) ?? DaemonScope.current;
  if (daemon == null) return;
  if (!kMobile && ShellPanelScope.maybeOf(c) != null) {
    presentScreen<void>(
      c,
      style: PanelStyle.drawer,
      purpose: ShellPanelPurpose.artifacts,
      panelId: 'all',
      title: 'Artifacts',
      builder: (ctx, _) => ArtifactsScreen(client: daemon),
    );
    return;
  }
  Navigator.of(c).push<void>(
    AppPageRoute<void>(builder: (_) => ArtifactsScreen(client: daemon)),
  );
}

/// Canvases, documents, images, PDFs and files in one searchable list.
class ArtifactsScreen extends StatefulWidget {
  const ArtifactsScreen(
      {super.key, required this.client, this.tabRoot = false});

  final DaemonClient client;

  /// Phone tab root on the bottom bar: no back arrow, since the bar is the
  /// way out.
  final bool tabRoot;

  @override
  State<ArtifactsScreen> createState() => _ArtifactsScreenState();
}

class _ArtifactsScreenState extends State<ArtifactsScreen> {
  List<ArtifactCard>? _all;
  String? _error;
  String _query = '';
  String? _kind;
  bool _creating = false;
  bool _searchOpen = false;

  /// Desktop home: recent work as thumbnails (true) or as a list.
  bool _gridView = true;
  final _openFolds = <String>{};
  // Phone search text; the desktop field keeps its own.
  final _phoneQ = TextEditingController();
  // Desktop tab: the search field that opens inside the header row.
  final _deskQ = TextEditingController();
  final _deskQFocus = FocusNode(debugLabel: 'artifacts-search');
  // Desktop: the previewed artifact, and whether its pane takes the width.
  ArtifactCard? _selected;
  bool _expanded = false;
  Timer? _poll;
  int _loadSeq = 0;

  static const _kinds = <(String?, String)>[
    (null, 'All'),
    ('document', 'Documents'),
    ('canvas', 'Canvases'),
    ('image', 'Images'),
    ('pdf', 'PDFs'),
    ('file', 'Files'),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (!kMobile) {
      _poll = ActivityPoll(
          const Duration(seconds: 10), (_) => unawaited(_load(quiet: true)));
    }
  }

  @override
  void dispose() {
    _phoneQ.dispose();
    _deskQ.dispose();
    _deskQFocus.dispose();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_loadSeq;
    if (!quiet) setState(() => _error = null);
    try {
      final raw = await widget.client.getArtifactCards();
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _all = [
          for (final j in raw) ArtifactCard.fromJson(j),
        ].where((c) => c.id.isNotEmpty).toList();
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      if (!quiet || _all == null) setState(() => _error = '$e');
    }
  }

  Future<void> _newCanvas() async {
    final title = await _askTitle();
    if (title == null || !mounted) return;
    await _createCanvas(title);
  }

  Future<void> _createCanvas(String title) async {
    setState(() => _creating = true);
    try {
      final j = await widget.client.postCanvas(title);
      final id = j['canvas_id']?.toString() ?? '';
      if (id.isEmpty) throw 'The daemon returned no canvas id';
      if (!mounted) return;
      openCanvas(context, canvasId: id, title: j['title']?.toString() ?? title);
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not create canvas: $e')),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<String?> _askTitle() {
    if (kMobile) {
      return showMkSheet<String>(context,
          title: 'New canvas', builder: (_) => const NewCanvasSheet());
    }
    final controller = TextEditingController(text: 'Untitled canvas');
    return showDialog<String>(
      context: context,
      barrierColor: AppColors.modalScrim,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.md),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text('New canvas',
            style: sans(16, weight: W.title, color: AppColors.fg1)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: sans(14, color: AppColors.fg1),
          decoration: InputDecoration(
            hintText: 'Name',
            hintStyle: sans(14, color: AppColors.fg3),
          ),
          onSubmitted: (v) =>
              Navigator.of(ctx).pop(v.trim().isEmpty ? null : v.trim()),
        ),
        actions: [
          SizedBox(
            height: 44,
            child: TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: sans(13, color: AppColors.fg2)),
            ),
          ),
          SizedBox(
            height: 44,
            child: TextButton(
              onPressed: () {
                final t = controller.text.trim();
                Navigator.of(ctx).pop(t.isEmpty ? null : t);
              },
              child: Text('Create',
                  style: sans(13, weight: W.label, color: AppColors.fg1)),
            ),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  Widget _desktopKindChip(String? kind, String label) {
    final on = _kind == kind;
    return Material(
      color: on ? PaneRow.plate : Colors.transparent,
      borderRadius: BorderRadius.circular(PaneRow.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(PaneRow.radius),
        hoverColor: AppColors.hoverPlate,
        onTap: () => setState(() => _kind = kind),
        child: Container(
          height: PaneRow.pill,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          child: Text(label,
              maxLines: 1,
              style: sans(PaneRow.label,
                  color: on ? PaneRow.labelOn : PaneRow.labelOff)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final shown = all == null
        ? const <ArtifactCard>[]
        : filterArtifactCards(all, query: _query, kind: _kind);
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    final searchW = ToastAvoid(
        child: Padding(
      padding: kMobile
          ? EdgeInsets.symmetric(horizontal: S.s16)
          : tabRoot
              ? const EdgeInsets.fromLTRB(24, 4, 24, 0)
              : const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Container(
        height: kMobile ? 44 : 32,
        padding: EdgeInsets.symmetric(horizontal: kMobile ? S.s12 : 10),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface2 : AppColors.surface1,
          borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(8)),
        ),
        child: Row(
          children: [
            AppIcon('search',
                size: kMobile ? 16 : 13,
                color: AppColors.fg3),
            SizedBox(width: S.s8),
            Expanded(
              child: Semantics(
                textField: true,
                label: 'Search artifacts',
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  style: sans(kMobile ? 13 : 12.5, color: AppColors.fg1),
                  cursorColor: kMobile ? AppColors.fg1 : AppColors.accent,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search artifacts',
                    hintStyle: sans(kMobile ? 13 : 12.5,
                        color: AppColors.fg3),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    final chipsW = kMobile
        ? ToastAvoid(
            child: SizedBox(
            height: kTapTarget + S.s8,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: S.s12, vertical: S.s4),
              children: [
                for (final (kind, label) in _kinds)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: S.s4),
                    child: Semantics(
                      button: true,
                      selected: _kind == kind,
                      label: 'Show $label',
                      excludeSemantics: true,
                      child: Material(
                        color: _kind == kind
                            ? AppColors.surface3
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(R.chip),
                        child: InkWell(
                          onTap: () => setState(() => _kind = kind),
                          borderRadius: BorderRadius.circular(R.chip),
                          child: Container(
                            constraints: BoxConstraints(
                                minHeight: kTapTarget, minWidth: kTapTarget),
                            padding: EdgeInsets.symmetric(horizontal: S.s12),
                            alignment: Alignment.center,
                            child: Text(label,
                                style: sans(13,
                                    weight: _kind == kind ? W.label : W.body,
                                    color: _kind == kind
                                        ? AppColors.fg1
                                        : AppColors.fg2)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ))
        : ToastAvoid(
            child: Padding(
            padding: tabRoot
                ? const EdgeInsets.fromLTRB(24, 0, 24, 8)
                : const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: SizedBox(
              height: PaneRow.pill,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _kinds.length,
                separatorBuilder: (_, __) => const SizedBox(width: 2),
                itemBuilder: (_, i) =>
                    _desktopKindChip(_kinds[i].$1, _kinds[i].$2),
              ),
            ),
          ));
    if (kMobile) return _phone(shown, all ?? const []);
    return _desktop(shown, searchW, chipsW, tabRoot: tabRoot);
  }

  /// Desktop: the Tasks layout. A header strip and compact rows on the left,
  /// the selected artifact on the right; expand gives the preview the width.
  Widget _desktop(List<ArtifactCard> shown, Widget searchW, Widget chipsW,
      {required bool tabRoot}) {
    final total = _all?.length ?? 0;
    final master = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!tabRoot)
          ToastAvoid(
            child: Container(
              height: PaneRow.height,
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
              decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(
                          color: AppColors.paneLine,
                          width: AppColors.hairline))),
              child: Row(children: [
                if (Navigator.of(context).canPop()) ...[
                  IconBtn('chevron-left',
                      size: 28,
                      iconSize: 13,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 2),
                ],
                Text('Artifacts',
                    style: sans(13.5, weight: W.label, color: PaneRow.labelOn)),
                if (total > 0) ...[
                  const SizedBox(width: 8),
                  Text('$total',
                      style: sans(12.5, color: AppColors.fg3, tabular: true)),
                ],
                const Spacer(),
                IconBtn('search',
                    size: 28,
                    iconSize: 13,
                    active: _searchOpen,
                    tooltip: 'Search artifacts',
                    onTap: () => setState(() {
                          _searchOpen = !_searchOpen;
                          if (!_searchOpen) _query = '';
                        })),
                const SizedBox(width: 4),
                HeaderAction('New canvas',
                    onTap: _creating ? null : _newCanvas),
              ]),
            ),
          ),
        if (!tabRoot) ...[
          Reveal(show: _searchOpen, child: searchW),
          const SizedBox(height: 8),
          chipsW,
        ],
        Expanded(child: _body(shown)),
      ],
    );
    final sel = _selected;
    final Widget detail;
    if (sel == null) {
      detail = const TaskEmptyNote(
          title: 'Select an artifact');
    } else {
      final expand = IconBtn(_expanded ? 'minimize' : 'expand',
          size: 28,
          iconSize: 13,
          tooltip: _expanded ? 'Show the list' : 'Expand',
          onTap: () => setState(() => _expanded = !_expanded));
      // Not 'Close': the shell hides that inside a tab, which has its own.
      final close = IconBtn('x',
          size: 28,
          iconSize: 13,
          tooltip: 'Close preview',
          onTap: () => setState(() {
                _selected = null;
                _expanded = false;
              }));
      final doc = sel.documentRef;
      detail = sel.isCanvas || doc == null
          ? _canvasPreview(sel, [expand, close])
          : ArtifactViewer(
              key: ValueKey('artifact-preview-${sel.id}'),
              client: widget.client,
              session: doc.session,
              id: doc.id,
              headerActions: [expand, close],
            );
    }
    Widget panes(double width) {
      final narrow = tabRoot && width < kShellCompact;
      if (_all != null && _all!.isEmpty) return master;
      if (narrow) return sel == null ? master : detail;
      final detailW = (width * 0.42).clamp(360.0, 560.0).toDouble();
      final wide = _expanded && sel != null;
      final masterW = (width - detailW - AppColors.hairline)
          .clamp(0.0, double.infinity)
          .toDouble();
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Reveal(
          show: !wide,
          axis: Axis.horizontal,
          fade: false,
          child: SizedBox(
            width: masterW + AppColors.hairline,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: master),
              Container(width: AppColors.hairline, color: AppColors.paneLine),
            ]),
          ),
        ),
        Expanded(child: detail),
      ]);
    }

    // A tab with nothing chosen opens on the make box and recent work; an
    // item opens beside the list, as before.
    final body = tabRoot && sel == null && _all != null && _error == null
        ? ArtifactsMakeHome(
            client: widget.client,
            cards: shown,
            total: total,
            grid: _gridView,
            list: _body(shown),
            onOpen: (c) => setState(() => _selected = c),
            onNewCanvas: _createCanvas,
          )
        : LayoutBuilder(builder: (context, box) => panes(box.maxWidth));
    return ColoredBox(
      color: AppColors.bg,
      child: tabRoot
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tabHeader(),
              Expanded(child: body),
            ])
          : body,
    );
  }

  /// Desktop tab header, laid out like the Sessions page: the title, kind
  /// tabs with their counts, then search and New canvas on the right. Search
  /// opens as a field in the same row, so the list never moves down.
  Widget _tabHeader() {
    final all = _all ?? const <ArtifactCard>[];
    int count(String? kind) =>
        filterArtifactCards(all, query: _query, kind: kind).length;
    void closeSearch() => setState(() {
          _searchOpen = false;
          _query = '';
          _deskQ.clear();
        });
    final field = Container(
      key: const ValueKey('artifacts-search-field'),
      width: 220,
      height: 28,
      padding: const EdgeInsets.only(left: 9, right: 2),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(R.of(6)),
      ),
      child: Row(children: [
        AppIcon('search', size: 12, color: AppColors.fg3),
        const SizedBox(width: 7),
        Expanded(
          child: Focus(
            onKeyEvent: (_, e) {
              if (e is KeyDownEvent &&
                  e.logicalKey == LogicalKeyboardKey.escape) {
                closeSearch();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Semantics(
              textField: true,
              label: 'Search artifacts',
              child: TextField(
                controller: _deskQ,
                focusNode: _deskQFocus,
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                style: sans(12.5, color: AppColors.fg1),
                cursorColor: AppColors.accent,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Search artifacts',
                  hintStyle: sans(12.5, color: AppColors.fg3),
                ),
              ),
            ),
          ),
        ),
        IconBtn('x',
            size: 24,
            iconSize: 11,
            tooltip: 'Close search',
            onTap: closeSearch),
      ]),
    );
    return ToastAvoid(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 16, 10),
        child: Row(children: [
          Text('Artifacts',
              style: sans(14.5, weight: W.title, color: AppColors.fg1)),
          const SizedBox(width: 16),
          Expanded(
            child: all.isEmpty
                ? const SizedBox.shrink()
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      // While searching, kinds with no matches step aside.
                      for (final (kind, label) in _kinds)
                        if (kind == null ||
                            _kind == kind ||
                            _query.trim().isEmpty ||
                            count(kind) > 0) ...[
                        InboxFilterChip(
                          key: ValueKey('artifacts-kind-${kind ?? 'all'}'),
                          label: label,
                          count: count(kind),
                          selected: _kind == kind,
                          onTap: () => setState(() => _kind = kind),
                        ),
                        const SizedBox(width: 2),
                      ],
                    ]),
                  ),
          ),
          const SizedBox(width: 8),
          if (_selected == null) ...[
            _ViewToggle(
              grid: _gridView,
              onChanged: (g) => setState(() => _gridView = g),
            ),
            const SizedBox(width: 6),
          ],
          if (_searchOpen)
            field
          else
            IconBtn('search',
                size: 28,
                iconSize: 13,
                tooltip: 'Search artifacts',
                onTap: () => setState(() => _searchOpen = true)),
          const SizedBox(width: 4),
          HeaderAction('New canvas', onTap: _creating ? null : _newCanvas),
        ]),
      ),
    );
  }

  Widget _canvasPreview(ArtifactCard c, List<Widget> actions) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: PaneRow.height,
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: AppColors.paneLine, width: AppColors.hairline))),
            child: Row(children: [
              Expanded(
                child: Text(c.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, weight: W.label, color: AppColors.fg1)),
              ),
              ...actions,
            ]),
          ),
          Expanded(
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                AppIcon('grid', size: 22, color: AppColors.fg3),
                const SizedBox(height: 10),
                Text('${c.kindLabel}  ·  r${c.rev}',
                    style: sans(12, color: AppColors.fg3)),
                const SizedBox(height: 14),
                Btn('Open canvas',
                    small: true,
                    variant: BtnVariant.surface,
                    onTap: () => openArtifactCard(context, widget.client, c)),
              ]),
            ),
          ),
        ],
      );

  /// Phone: large title with search and Show in the header, the kind
  /// filter group, then a two-column grid of preview cards.
  Widget _phone(List<ArtifactCard> shown, List<ArtifactCard> all) {
    final a = kAndroidLook;
    final canPop = Navigator.of(context).canPop();
    final actions = [
      MkAction('search', 'Search', () => setState(() => _searchOpen = true)),
      MkAction('sliders-horizontal', 'Show', _openShow),
    ];
    final head = <Widget>[
      // The kind capsule lives in search; a narrowed kind stays visible.
      if (!_searchOpen && all.isNotEmpty && _kind != null)
        _phoneFilters(all.length),
    ];
    final composerGap = MkIndexComposer.clearance(context);
    final Widget list;
    if (_error != null || _all == null || shown.isEmpty) {
      list = MkScrollList(
          empty: _body(shown), bottom: composerGap, children: head);
    } else {
      final body = <Widget>[...head];
      for (final (label, items) in _sections(shown)) {
        body.add(MkIndexLabel(label, key: ValueKey('label-$label')));
        for (final run in _folds(items)) {
          if (run.length == 1) {
            body.add(_artifactRow(run.first));
            continue;
          }
          final key = '${run.first.kind}|${run.first.session}|${run.first.id}';
          final open = _openFolds.contains(key);
          body.add(_foldRow(run, open: open, onTap: () => setState(() {
                if (!_openFolds.remove(key)) _openFolds.add(key);
              })));
          if (open) body.addAll([for (final c in run) _artifactRow(c)]);
        }
      }
      list = ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(bottom: composerGap),
        children: body,
      );
    }
    final sheet = MkIndexSheet(
      child: Stack(fit: StackFit.expand, children: [
        list,
        // An empty page offers its one extended FAB instead (section 7).
        if (_all?.isEmpty != true)
          MkIndexComposerDock(
          child: MkIndexComposer(
              hint: 'Start a canvas',
              enabled: !_creating,
              onTap: _newCanvas),
        ),
      ]),
    );
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: CollapsingRoot(
          title: 'Artifacts',
          searchBar: _searchOpen
              ? MkSearchBar(
                  controller: _phoneQ,
                  hint: 'Search artifacts',
                  onChanged: (v) => setState(() => _query = v),
                  onClose: () => setState(() {
                        _searchOpen = false;
                        _phoneQ.clear();
                        _query = '';
                      }))
              : null,
          searchContext: all.isNotEmpty ? _phoneFilters(all.length) : null,
          leading: canPop && !widget.tabRoot
              ? MkIconButton(
                  icon: a ? 'arrow-left' : 'chevron-left',
                  label: 'Back',
                  onTap: () => Navigator.of(context).maybePop())
              : null,
          // The kit puts these on the title row (iPhone glass capsule) or in
          // the app bar (Android).
          actions: [
            for (final x in actions)
              MkIconButton(
                  icon: x.icon, label: x.label, onTap: x.onTap, bare: !a)
          ],
          child: sheet,
        ),
      ),
    );
  }

  /// Time sections for the phone list, newest first.
  static List<(String, List<ArtifactCard>)> _sections(List<ArtifactCard> l) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String bucket(ArtifactCard c) {
      final t = c.updatedAt?.toLocal();
      if (t == null) return 'Older';
      if (now.difference(t).inMinutes < 60) return 'Last hour';
      if (!t.isBefore(today)) return 'Earlier today';
      if (!t.isBefore(today.subtract(const Duration(days: 1)))) {
        return 'Yesterday';
      }
      return 'Older';
    }

    final out = <(String, List<ArtifactCard>)>[];
    for (final c in l) {
      final b = bucket(c);
      if (out.isEmpty || out.last.$1 != b) out.add((b, []));
      out.last.$2.add(c);
    }
    return out;
  }

  /// Repeat renders fold: three or more same-kind artifacts from one
  /// session in a row become one stacked row.
  static List<List<ArtifactCard>> _folds(List<ArtifactCard> l) {
    final out = <List<ArtifactCard>>[];
    for (final c in l) {
      final last = out.isEmpty ? null : out.last;
      if (last != null &&
          !c.isCanvas &&
          c.session != null &&
          last.first.session == c.session &&
          last.first.kind == c.kind) {
        last.add(c);
      } else {
        out.add([c]);
      }
    }
    return [
      for (final run in out)
        if (run.length >= 3) run else ...[for (final c in run) [c]]
    ];
  }

  static String _author(ArtifactCard c) =>
      c.author == null ? '' : (c.author == 'user' ? 'You' : c.author!);

  static String _tileIcon(ArtifactCard c) => switch (c.kind) {
        'canvas' => 'grid',
        'image' => 'image',
        'pdf' => 'pdf',
        'document' => 'file-text',
        _ => switch (c.subkind) {
            'video' => 'play',
            'code' || 'html' => 'file-code',
            _ => 'file',
          },
      };

  /// The 46 preview tile: the thumbnail when there is one, else the kind
  /// glyph on a tonal square.
  Widget _tile(ArtifactCard c) {
    final glyph = Center(
        child: AppIcon(_tileIcon(c), size: 22, color: AppColors.fg2));
    return Container(
      width: 46,
      height: 46,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
          color: AppColors.surface2, borderRadius: BorderRadius.circular(12)),
      child: (c.thumbUrl ?? '').isEmpty
          ? glyph
          : Image(
              image: widget.client.canvasImage(c.thumbUrl!, rev: c.rev),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorBuilder: (_, __, ___) => glyph,
            ),
    );
  }

  Widget _artifactRow(ArtifactCard c) {
    final meta = [
      c.kindLabel,
      if (_author(c).isNotEmpty) _author(c),
      if (c.updatedAt != null) _ago(c.updatedAt!),
    ].join(' \u00b7 ');
    return MkIndexRow(
      key: ValueKey('artifact-${c.id}'),
      leading: SizedBox(width: 46, height: 46, child: _tile(c)),
      title: c.displayTitle,
      meta: meta,
      semanticLabel: 'Open ${c.kindLabel.toLowerCase()} ${c.displayTitle}, '
          '$meta',
      onTap: () => openArtifactCard(context, widget.client, c),
    );
  }

  /// A folded run: the tile stacked over a second, "7 videos", the run's
  /// author and age span, a chevron that opens it in place.
  Widget _foldRow(List<ArtifactCard> run,
      {required bool open, required VoidCallback onTap}) {
    final first = run.first;
    final noun = switch (_tileIcon(first)) {
      'play' => 'videos',
      'image' => 'images',
      'pdf' => 'PDFs',
      'file-text' => 'documents',
      _ => 'files',
    };
    final times = [
      for (final c in run)
        if (c.updatedAt != null) _ago(c.updatedAt!)
    ];
    final span = times.isEmpty
        ? ''
        : times.first == times.last
            ? times.first
            : '${times.first}\u2013${times.last}';
    final meta = [
      '${run.length} $noun',
      if (_author(first).isNotEmpty) _author(first),
      if (span.isNotEmpty) span,
    ].join(' \u00b7 ');
    final title = _runTitle(run);
    return MkIndexRow(
      key: ValueKey('artifact-fold-${first.id}'),
      leading: SizedBox(
        width: 46,
        height: 46,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: 5,
            right: 5,
            top: -5,
            height: 20,
            child: Container(
                decoration: BoxDecoration(
                    color: AppColors.surface3,
                    borderRadius: BorderRadius.circular(10))),
          ),
          _tile(first),
        ]),
      ),
      title: title,
      meta: meta,
      trailing: AppIcon(open ? 'chevron-down' : 'chevron-right',
          size: 18, color: AppColors.fg3),
      semanticLabel: '$title, $meta, ${open ? 'expanded' : 'collapsed'}',
      onTap: onTap,
    );
  }

  /// The shared title of a run: the common word prefix, else the newest.
  static String _runTitle(List<ArtifactCard> run) {
    final words = [for (final c in run) c.displayTitle.split(' ')];
    var n = 0;
    while (words.every((w) => w.length > n && w[n] == words.first[n])) {
      n++;
    }
    final common = words.first
        .take(n)
        .join(' ')
        .replaceAll(RegExp(r'[\s\-\u2013\u2014:\u00b7]+$'), '');
    return common.length >= 4 ? common : run.first.displayTitle;
  }

  // The board shows All, Documents, Images and Canvases; PDFs and Files are
  // picked from Show and join the group while selected.
  Widget _phoneFilters(int total) {
    const main = <(String?, String)>[
      (null, 'All'),
      ('document', 'Documents'),
      ('image', 'Images'),
      ('canvas', 'Canvases'),
    ];
    final extra = _kinds.where((k) => k.$1 == _kind && !main.contains(k));
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: ToastAvoid(
        child: MkFilterGroup<String?>(
          padding: MK.filterPad,
          options: [
            for (final (k, l) in [...main, ...extra])
              MkFilter(k, l, count: k == null ? total : null),
          ],
          selected: _kind,
          onSelect: (k) => setState(() => _kind = k),
        ),
      ),
    );
  }

  static String _kindIcon(String? k) => switch (k) {
        null => 'layers',
        'canvas' => 'grid',
        'image' => 'image',
        'pdf' => 'pdf',
        'document' => 'file-text',
        _ => 'file',
      };

  Future<void> _openShow() async {
    const all = '__all';
    final picked = await showAppMenu<String>(
      context,
      title: 'Show',
      items: [
        for (final (k, l) in _kinds)
          appMenuItem(
            value: k ?? all,
            label: l,
            icon: _kindIcon(k),
            selected: _kind == k,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() => _kind = picked == all ? null : picked);
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours < 24) return '${d.inHours}h';
    return '${d.inDays}d';
  }

  Widget _quietNote(String icon, String title, String body, {Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 18, color: AppColors.fg3),
          const SizedBox(height: 10),
          Text(title,
              textAlign: TextAlign.center,
              style: sans(12.5, weight: W.label, color: AppColors.fg3)),
          const SizedBox(height: 4),
          Text(body,
              textAlign: TextAlign.center,
              style: sans(12, height: 1.4, color: AppColors.fg3)),
          if (action != null) ...[const SizedBox(height: 12), action],
        ]),
      ),
    );
  }

  /// Phone empty states: what is missing, in the words of the filter in
  /// force, with the page's one creation (a canvas) where it fits.
  Widget _phoneEmpty() {
    final label = _kinds.firstWhere((k) => k.$1 == _kind).$2;
    if (_query.trim().isNotEmpty) {
      return MkSearchEmpty(
          query: _query,
          scope: _kind == null ? null : label,
          onClear: () => setState(() {
                _phoneQ.clear();
                _query = '';
              }));
    }
    if (_all!.isEmpty) {
      return MkIndexEmpty(
          title: 'No artifacts yet',
          body: 'Canvases, documents and files agents share gather here.',
          actionLabel: 'Start a canvas',
          actionKey: const ValueKey('empty-new-canvas'),
          onAction: _creating ? null : _newCanvas);
    }
    return switch (_kind) {
      'canvas' => MkIndexEmpty(
          title: 'No canvases yet',
          body: 'Start one to sketch a plan or a board, or ask an agent.',
          actionLabel: 'Start a canvas',
          actionKey: const ValueKey('empty-new-canvas'),
          onAction: _creating ? null : _newCanvas),
      'document' => const MkIndexEmpty(
          mood: EmptyMood.resting,
          title: 'No documents yet',
          body: 'Documents agents write will appear here.'),
      'image' => const MkIndexEmpty(
          mood: EmptyMood.resting,
          title: 'No images yet',
          body: 'Screenshots and images agents share will appear here.'),
      'pdf' => const MkIndexEmpty(
          mood: EmptyMood.resting,
          title: 'No PDFs yet',
          body: 'PDFs agents share will appear here.'),
      _ => MkIndexEmpty(
          mood: EmptyMood.resting,
          title: 'No ${label.toLowerCase()} yet',
          body: 'Files agents share will appear here.'),
    };
  }

  Widget _body(List<ArtifactCard> shown) {
    if (_error != null) {
      return kMobile
          ? EmptyState(
              icon: 'alert-circle',
              title: "Couldn't load artifacts",
              body: 'Check that your Mac is on, then try again.',
              action: StateButton('Retry', onTap: _load))
          : _quietNote('alert-circle', "Couldn't load artifacts",
              'Check that your Mac is on, then try again.',
              action: Btn('Retry',
                  small: true, variant: BtnVariant.surface, onTap: _load));
    }
    if (_all == null) return const Center(child: DelayedSpinner(size: 22));
    if (shown.isEmpty) {
      if (!kMobile) {
        return _all!.isEmpty
            ? _quietNote('layers', 'No artifacts',
                'Agents will share canvases and files here.')
            : _quietNote(
                'search', 'No matches', 'Nothing matches your search.');
      }
      return _phoneEmpty();
    }
    final inset =
        !kMobile && ShellPanelRoot.isRoot(context) ? 24.0 : S.s8;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(inset, S.s4, inset, S.s24),
      itemCount: shown.length,
      itemBuilder: (_, i) => kMobile ? _row(shown[i]) : _deskRow(shown[i]),
    );
  }

  /// Desktop: one line per artifact, as the task rows. A tap previews it on
  /// the right; a double tap opens it in its own tab.
  Widget _deskRow(ArtifactCard c) {
    final on = _selected?.id == c.id;
    final author = c.author?.trim() ?? '';
    // Some producers record a file path as the author; that is not a who.
    final who = author == 'user' ? 'You' : (author.contains('/') ? '' : author);
    final meta = [c.kindLabel, if (who.isNotEmpty) who].join('  ·  ');
    return Semantics(
      button: true,
      selected: on,
      label: 'Preview ${c.kindLabel.toLowerCase()} ${c.displayTitle}',
      excludeSemantics: true,
      child: Material(
        color: on ? PaneRow.plate : Colors.transparent,
        borderRadius: BorderRadius.circular(PaneRow.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(PaneRow.radius),
          hoverColor: AppColors.hoverPlate,
          onTap: () => setState(() => _selected = c),
          onDoubleTap: () => openArtifactCard(context, widget.client, c),
          child: SizedBox(
            height: 32,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                AppIcon(
                    switch (c.kind) {
                      'canvas' => 'grid',
                      'image' => 'image',
                      'pdf' => 'pdf',
                      'document' => 'file-text',
                      _ => 'file',
                    },
                    size: 14,
                    color: AppColors.fg3),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(c.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13, color: AppColors.fg1)),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: Text(meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg3)),
                ),
                SizedBox(
                  width: 44,
                  child: Text(
                      c.updatedAt == null
                          ? ''
                          : formatCanvasRelativeTime(c.updatedAt!),
                      maxLines: 1,
                      textAlign: TextAlign.right,
                      style: sans(11.5, color: AppColors.fg3, tabular: true)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(ArtifactCard c) {
    final detail = [
      c.kindLabel,
      if (c.rev > 0) 'r${c.rev}',
      if (c.author != null) c.author == 'user' ? 'You' : c.author!,
      if (c.updatedAt != null) formatCanvasRelativeTime(c.updatedAt!),
    ].join(' · ');
    final icon = AppIcon(
      switch (c.kind) {
        'canvas' => 'grid',
        'image' => 'image',
        'pdf' => 'pdf',
        'document' => 'file-text',
        _ => 'file',
      },
      size: kMobile ? 20 : 14,
      color: AppColors.fg3,
    );
    return Semantics(
      button: true,
      label: 'Open ${c.kindLabel.toLowerCase()} ${c.displayTitle}, $detail',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(kMobile ? R.sm : PaneRow.radius),
        child: InkWell(
          onTap: () => openArtifactCard(context, widget.client, c),
          borderRadius: BorderRadius.circular(kMobile ? R.sm : PaneRow.radius),
          hoverColor: kMobile ? null : AppColors.hoverPlate,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: kMobile ? 64 : 48),
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: kMobile ? S.s12 : 10,
                  vertical: kMobile ? S.s8 : 6),
              child: Row(
                children: [
                  if (kMobile)
                    icon
                  else
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.tint1,
                        borderRadius: BorderRadius.circular(R.of(7)),
                      ),
                      child: icon,
                    ),
                  SizedBox(width: kMobile ? S.s12 : 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(c.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(kMobile ? 14 : 13,
                                weight: kMobile ? W.label : W.body,
                                color: kMobile
                                    ? AppColors.fg1
                                    : Color.lerp(
                                        AppColors.fg1, AppColors.fg2, 0.3))),
                        SizedBox(height: S.s2),
                        Text(detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(12,
                                color:
                                    kMobile ? AppColors.fg3 : AppColors.fg3)),
                      ],
                    ),
                  ),
                  AppIcon('chevron-right',
                      size: kMobile ? 16 : 13, color: AppColors.fg3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Phone: the New canvas sheet. It rides on the keyboard, name field first
/// and Create as the sheet's one compact primary pill; an empty name makes
/// an Untitled canvas.
class NewCanvasSheet extends StatefulWidget {
  const NewCanvasSheet({super.key});
  static const fallback = 'Untitled canvas';

  @override
  State<NewCanvasSheet> createState() => _NewCanvasSheetState();
}

class _NewCanvasSheetState extends State<NewCanvasSheet> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final t = _name.text.trim();
    Navigator.of(context).pop(t.isEmpty ? NewCanvasSheet.fallback : t);
  }

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final h = a ? 56.0 : 50.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: h,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: a ? AppColors.surface3 : AppColors.fg1.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(a ? 16 : 14),
          ),
          child: Semantics(
            textField: true,
            label: 'Canvas name',
            child: TextField(
              key: const ValueKey('new-canvas-name'),
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _create(),
              style: sans(16, color: AppColors.fg1),
              cursorColor: AppColors.fg1,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: NewCanvasSheet.fallback,
                // The name an empty field creates, so it reads stronger than
                // a plain placeholder (AA on the raised field in light).
                hintStyle: sans(16, color: AppColors.fg2),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: MkPill('Cancel',
                key: const ValueKey('new-canvas-cancel'),
                tone: MkPillTone.quiet,
                expand: true,
                onTap: () => Navigator.of(context).pop()),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: MkPill('Create',
                key: const ValueKey('new-canvas-create'),
                tone: MkPillTone.primary,
                expand: true,
                onTap: _create),
          ),
        ]),
      ],
    );
  }
}


/// Grid or list, as two small icon buttons on one plate.
class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.grid, required this.onChanged});
  final bool grid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String icon, String label, bool on, bool value) => Semantics(
          button: true,
          selected: on,
          label: label,
          excludeSemantics: true,
          child: GestureDetector(
            key: ValueKey('artifacts-view-${value ? 'grid' : 'list'}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: Motion.quick,
                width: 28,
                height: 24,
                decoration: BoxDecoration(
                  color: on ? AppColors.surface3 : Colors.transparent,
                  borderRadius: BorderRadius.circular(R.of(5)),
                ),
                child: Center(
                    child: AppIcon(icon,
                        size: 13, color: on ? AppColors.fg1 : AppColors.fg3)),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(R.of(7)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        seg('grid', 'Show as grid', grid, true),
        seg('list', 'Show as list', !grid, false),
      ]),
    );
  }
}

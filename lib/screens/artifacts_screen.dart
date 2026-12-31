import 'dart:async';

import 'package:flutter/material.dart';

import '../motion_routes.dart';
import '../plain_error.dart';
import '../toast_avoid.dart';
import 'mobile_home/collapsing_root.dart';
import '../api.dart';
import '../canvas/artifact_cards.dart';
import '../canvas/artifact_link_card.dart';
import '../canvas/canvas_nav.dart';
import '../media_views.dart' show DaemonScope;
import '../shell_panel.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../mobile_kit.dart';
import '../desk/artifacts/desk_artifacts_page.dart';

/// Counts the clicks that ask for the gallery, such as the rail's.
final ValueNotifier<int> artifactsHome = ValueNotifier(0);

/// Opens the one Artifacts list: a main-area shell tab on desktop, a page on
/// phone.
void openArtifactsList(BuildContext c) {
  final daemon = DaemonScope.maybeOf(c) ?? DaemonScope.current;
  if (daemon == null) return;
  if (focusArtifacts(c)) {
    artifactsHome.value++;
    return;
  }
  Navigator.of(c).push<void>(
    AppPageRoute<void>(builder: (_) => ArtifactsScreen(client: daemon)),
  );
}

/// Desktop: brings the Artifacts tab forward as it was left. False when there
/// is no shell to hold it.
bool focusArtifacts(BuildContext c) {
  final daemon = DaemonScope.maybeOf(c) ?? DaemonScope.current;
  final shell = ShellPanelScope.maybeOf(c);
  if (kMobile || daemon == null || shell == null) return false;
  // No session: the tab is found by it, and there is one gallery per machine.
  shell.open(ShellPanelRequest(
    purpose: ShellPanelPurpose.artifacts,
    id: 'all',
    client: daemon,
    title: 'Artifacts',
    builder: (_, __) => ArtifactsScreen(client: daemon),
  ));
  return true;
}

/// Canvases, documents, images, PDFs and files in one searchable list.
class ArtifactsScreen extends StatelessWidget {
  const ArtifactsScreen(
      {super.key, required this.client, this.tabRoot = false});

  final DaemonClient client;

  /// Phone tab root on the bottom bar: no back arrow, since the bar is the
  /// way out.
  final bool tabRoot;

  @override
  Widget build(BuildContext context) => kMobile
      ? _PhoneArtifacts(client: client, tabRoot: tabRoot)
      : DeskArtifactsPage(client: client);
}

class _PhoneArtifacts extends StatefulWidget {
  const _PhoneArtifacts({required this.client, required this.tabRoot});
  final DaemonClient client;
  final bool tabRoot;

  @override
  State<_PhoneArtifacts> createState() => _PhoneArtifactsState();
}

class _PhoneArtifactsState extends State<_PhoneArtifacts> {
  List<ArtifactCard>? _all;
  String? _error;
  String _query = '';
  String? _kind;
  bool _creating = false;
  bool _searchOpen = false;

  final _openFolds = <String>{};
  final _phoneQ = TextEditingController();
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
  }

  @override
  void dispose() {
    _phoneQ.dispose();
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
      if (!quiet || _all == null) setState(() => _error = thrownText(e));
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
        SnackBar(content: Text(shownError('Could not create canvas: ${thrownText(e)}'))),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<String?> _askTitle() => showMkSheet<String>(context,
      title: 'New canvas', builder: (_) => const NewCanvasSheet());

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final shown = all == null
        ? const <ArtifactCard>[]
        : filterArtifactCards(all, query: _query, kind: _kind);
    return _phone(shown, all ?? const []);
  }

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
          body.add(_foldRow(run,
              open: open,
              onTap: () => setState(() {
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
                hint: 'Start a canvas', enabled: !_creating, onTap: _newCanvas),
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
        if (run.length >= 3)
          run
        else ...[
          for (final c in run) [c]
        ]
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
    final glyph =
        Center(child: AppIcon(_tileIcon(c), size: 22, color: AppColors.fg2));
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
    // An empty kind offers the way back to everything.
    Widget showAll(String title, String body) => MkIndexEmpty(
        mood: EmptyMood.resting,
        title: title,
        body: body,
        actionLabel: 'Show all',
        actionKey: const ValueKey('empty-show-all'),
        quiet: true,
        onAction: () => setState(() => _kind = null));
    return switch (_kind) {
      'canvas' => MkIndexEmpty(
          title: 'No canvases yet',
          body: 'Start one to sketch a plan or a board, or ask an agent.',
          actionLabel: 'Start a canvas',
          actionKey: const ValueKey('empty-new-canvas'),
          onAction: _creating ? null : _newCanvas),
      'document' => showAll('No documents yet', 'Documents agents write will appear here.'),
      'image' => showAll('No images yet', 'Screenshots and images agents share will appear here.'),
      'pdf' => showAll('No PDFs yet', 'PDFs agents share will appear here.'),
      _ => showAll('No ${label.toLowerCase()} yet',
          'Files agents share will appear here.'),
    };
  }

  Widget _body(List<ArtifactCard> shown) {
    if (_error != null) {
      return EmptyState(
          icon: 'alert-circle',
          title: "Couldn't load artifacts",
          body: 'Check that your computer is on, then try again.',
          action: StateButton('Retry', onTap: _load));
    }
    if (_all == null) return const PhoneListSkeleton(lead: BoneLead.tile);
    return _phoneEmpty();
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
            color:
                a ? AppColors.surface3 : AppColors.fg1.withValues(alpha: 0.10),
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

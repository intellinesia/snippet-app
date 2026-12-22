import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../app_activity.dart';
import '../../canvas/artifact_cards.dart';
import '../../canvas/artifact_link_card.dart' show openArtifactCard;
import '../../canvas/canvas_nav.dart';
import '../../desk_tokens.dart';
import '../../motion.dart' show TabEnter;
import '../../platform.dart';
import '../../screens/agent_view_mode.dart' show activeShellPlace;
import '../../screens/artifact_viewer.dart';
import '../../screens/artifacts_home.dart';
import '../../screens/artifacts_screen.dart';
import '../../screens/file_preview_parts.dart' show PreviewNotice;
import '../../theme.dart';
import '../../toast_avoid.dart';
import '../../widgets.dart';
import '../desk_layout.dart' show deskNarrow;
import '../desk_list.dart';
import '../desk_list_model.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
import '../desk_seam.dart';
import '../reader/reader_header.dart';
import 'artifact_model.dart';

/// Desktop Artifacts: a gallery across the window, or one artifact beside the
/// list, which goes to the shell through [DeskSeam.toolList].
///
/// Keys: J/K or arrows move, / searches, Escape steps back.
class DeskArtifactsPage extends StatefulWidget {
  const DeskArtifactsPage({super.key, required this.client});
  final DaemonClient client;

  @override
  State<DeskArtifactsPage> createState() => _DeskArtifactsPageState();
}

class _DeskArtifactsPageState extends State<DeskArtifactsPage> {
  late final _previews = ArtifactPreviews(widget.client);
  final _draft = MakeDraft();
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'artifacts-search');
  final _readerKeys = FocusNode(debugLabel: 'artifacts-reader');
  final _listKeys = FocusNode(debugLabel: 'artifacts-list');
  final _scroll = ScrollController();
  final _rowKeys = <String, GlobalKey>{};

  /// Rebuilds the list, which lives in the shell's column.
  final _listTick = ValueNotifier(0);
  late final _tool = (place: 'artifacts', list: _buildList);

  List<ArtifactCard>? _all;
  bool _failed = false;
  String? _kind;
  bool _searching = false;
  bool _grid = true;
  bool _creating = false;
  Map<String, String> _agentNames = const {};

  /// The open artifact; null shows the gallery.
  ArtifactCard? _open;
  bool _full = false;
  Timer? _poll;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadAgents());
    _poll = ActivityPoll(
        const Duration(seconds: 10), (_) => unawaited(_load(quiet: true)));
    artifactsHome.addListener(_goHome);
    activeShellPlace.addListener(_publish);
    _publish();
  }

  @override
  void didUpdateWidget(DeskArtifactsPage old) {
    super.didUpdateWidget(old);
    _publish();
  }

  @override
  void dispose() {
    artifactsHome.removeListener(_goHome);
    activeShellPlace.removeListener(_publish);
    final tool = _tool;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (seam.toolList.value != tool) return;
      seam.toolList.value = null;
      seam.fullWidth.value = null;
    });
    _poll?.cancel();
    _draft.dispose();
    _search.dispose();
    _searchFocus.dispose();
    _readerKeys.dispose();
    _listKeys.dispose();
    _scroll.dispose();
    _listTick.dispose();
    super.dispose();
  }

  /// Another machine's Artifacts tab can be mounted too; the one on show wins.
  void _publish() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = context.findAncestorWidgetOfExactType<TabEnter>();
      if (tab != null && !tab.active) return;
      DeskSeam.instance.toolList.value = _tool;
      DeskSeam.instance.fullWidth.value =
          _open == null || _full ? 'artifacts' : null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _set(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _listTick.value++;
    _publish();
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_loadSeq;
    if (!quiet && _failed) _set(() => _failed = false);
    try {
      final raw = await widget.client.getArtifactCards();
      if (!mounted || seq != _loadSeq) return;
      _set(() {
        _all = [
          for (final j in raw) ArtifactCard.fromJson(j),
        ].where((c) => c.id.isNotEmpty).toList();
        _failed = false;
      });
    } catch (_) {
      if (mounted && seq == _loadSeq && _all == null) {
        _set(() => _failed = true);
      }
    }
  }

  Future<void> _loadAgents() async {
    try {
      final agents = await widget.client.coordinationAgents();
      _set(() => _agentNames = {
            for (final a in agents) a.id: a.isLead ? 'Lead' : a.humanName,
          });
    } catch (_) {}
  }

  List<ArtifactCard> get _shown =>
      filterArtifactCards(_all ?? const [], query: _search.text, kind: _kind);

  List<(String, List<ArtifactCard>)> get _sections =>
      artifactSections(_shown, DateTime.now());

  // Actions --------------------------------------------------------------

  void _show(ArtifactCard c) {
    _set(() {
      _open = c;
      _searching = false;
    });
    _readerKeys.requestFocus();
    // The tab is already open: this only closes a list over the reader.
    if (deskNarrow(MediaQuery.sizeOf(context).width)) focusArtifacts(context);
  }

  void _goHome() => _set(() {
        _open = null;
        _full = false;
      });

  void _closeSearch() {
    _search.clear();
    _set(() => _searching = false);
    _readerKeys.requestFocus();
  }

  void _step(int by) {
    final open = _open;
    if (open == null) return;
    final list = [for (final s in _sections) ...s.$2];
    final next = list.indexWhere((c) => c.id == open.id) + by;
    if (next < 0 || next >= list.length) return;
    _set(() => _open = list[next]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rowKeys[list[next].id]?.currentContext;
      if (row == null || !row.mounted) return;
      if (next == 0) return _scroll.jumpTo(0);
      Scrollable.ensureVisible(row,
          alignmentPolicy: by > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  Future<void> _menu(ArtifactCard c, Offset point) async {
    final pick =
        await showAppMenu<String>(context, point: point, minWidth: 190, items: [
      appMenuItem(value: 'open', label: 'Open', icon: 'eye'),
      if (c.isCanvas || c.documentRef != null)
        appMenuItem(
            value: 'out',
            label: c.isCanvas ? 'Open canvas' : 'Open large preview',
            icon: 'expand'),
    ]);
    if (!mounted) return;
    switch (pick) {
      case 'open':
        _show(c);
      case 'out':
        openArtifactCard(context, widget.client, c);
    }
  }

  Future<void> _newCanvas() async {
    final title = await _askTitle();
    if (title == null || !mounted) return;
    try {
      await _createCanvas(title);
    } catch (_) {
      if (mounted) {
        toast(context, "Couldn't create the canvas. Try again.", danger: true);
      }
    }
  }

  Future<void> _createCanvas(String title) async {
    if (_creating) return;
    _set(() => _creating = true);
    try {
      final j = await widget.client.postCanvas(title);
      final id = j['canvas_id']?.toString() ?? '';
      if (id.isEmpty) throw 'The daemon returned no canvas id';
      if (!mounted) return;
      openCanvas(context, canvasId: id, title: j['title']?.toString() ?? title);
      unawaited(_load(quiet: true));
    } finally {
      _set(() => _creating = false);
    }
  }

  Future<String?> _askTitle() {
    final name = TextEditingController(text: 'Untitled canvas');
    return showDialog<String>(
      context: context,
      barrierColor: AppColors.modalScrim,
      builder: (ctx) {
        void create() {
          final t = name.text.trim();
          Navigator.of(ctx).pop(t.isEmpty ? null : t);
        }

        return AlertDialog(
          backgroundColor: AppColors.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: AppColors.border),
          ),
          title: Text('New canvas',
              style: sans(15.5, weight: W.title, color: AppColors.fg1)),
          content: TextField(
            controller: name,
            autofocus: true,
            style: sans(14, color: AppColors.fg1),
            cursorColor: AppColors.fg1,
            decoration: InputDecoration(
              hintText: 'Name',
              hintStyle: sans(14, color: Desk.time),
            ),
            onSubmitted: (_) => create(),
          ),
          actions: [
            Btn('Cancel',
                variant: BtnVariant.ghost,
                onTap: () => Navigator.of(ctx).pop()),
            Btn('Create', onTap: create),
          ],
        );
      },
    ).whenComplete(name.dispose);
  }

  // Keys -----------------------------------------------------------------

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final focus = FocusManager.instance.primaryFocus;
    final typing =
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing && focus != _searchFocus) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.escape && e is KeyDownEvent) {
      if (typing || _searching) {
        _closeSearch();
      } else if (_full) {
        _set(() => _full = false);
      } else if (_open != null) {
        _goHome();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (_open != null && k == LogicalKeyboardKey.arrowDown ||
        _open != null && !typing && k == LogicalKeyboardKey.keyJ) {
      _step(1);
    } else if (_open != null && k == LogicalKeyboardKey.arrowUp ||
        _open != null && !typing && k == LogicalKeyboardKey.keyK) {
      _step(-1);
    } else if (!typing && k == LogicalKeyboardKey.slash) {
      _set(() {
        _full = false;
        _searching = _open == null;
      });
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _searchFocus.requestFocus());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // List -----------------------------------------------------------------

  Widget _buildList(BuildContext context) => ValueListenableBuilder(
        valueListenable: _listTick,
        // The gallery holds the search field while it is on show.
        builder: (context, _, __) => !mounted || _open == null
            ? const SizedBox.shrink()
            : Focus(
                focusNode: _listKeys,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(height: kMacOS ? kMacTitlebar : 0),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 10, 0),
                      child: Row(children: [
                        Expanded(child: _searchField()),
                        const SizedBox(width: 4),
                        DeskNew(
                            label: 'New canvas',
                            onTap: (_) => unawaited(_newCanvas())),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 6, 0),
                      child: Wrap(spacing: 2, runSpacing: 2, children: [
                        for (final (kind, label) in artifactKinds)
                          DeskFilterChip(
                            key: ValueKey('desk-artifacts-${kind ?? 'all'}'),
                            label: label,
                            selected: _kind == kind,
                            onTap: () {
                              _set(() => _kind = kind);
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                            },
                          ),
                      ]),
                    ),
                    Expanded(child: _rows()),
                  ],
                ),
              ),
      );

  Widget _rows() {
    final note = _note();
    if (note != null) return note;
    final flat = <Object>[
      for (final (label, cards) in _sections) ...[label, ...cards],
    ];
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      itemCount: flat.length,
      itemBuilder: (_, i) => switch (flat[i]) {
        final ArtifactCard c => Padding(
            key: _rowKeys.putIfAbsent(c.id, GlobalKey.new),
            padding: const EdgeInsets.only(bottom: 1),
            child: _row(c),
          ),
        final label => DeskSectionLabel('$label'),
      },
    );
  }

  Widget _row(ArtifactCard c) {
    final source = artifactSource(c, _agentNames);
    final age = relativeTime(artifactAt(c));
    return DeskListRow(
      item: DeskItem(key: 'artifact:${c.id}', title: c.displayTitle),
      selected: _open?.id == c.id,
      spoken:
          [c.displayTitle, source, age].where((s) => s.isNotEmpty).join(', '),
      buttons: const [],
      onOpen: () => _show(c),
      onMenu: (point) => unawaited(_menu(c, point)),
      face: SizedBox(
        width: 32,
        child: Center(
          child: AppIcon(artifactType(c).icon, size: 20, color: Desk.listText),
        ),
      ),
      second: (context, color, _) => Row(children: [
        Expanded(
          child: Text(source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: deskRowSecond(color)),
        ),
        if (age.isNotEmpty) ...[
          const SizedBox(width: 16),
          Text(age, style: deskRowSecond(color)),
        ],
      ]),
    );
  }

  Widget _searchField() => ListenableBuilder(
        listenable: _searchFocus,
        builder: (context, _) => Container(
          key: const ValueKey('artifacts-search-field'),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.only(left: 11, right: 4),
          decoration: BoxDecoration(
              color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
          foregroundDecoration: deskFocusRing(_searchFocus.hasFocus, 10),
          child: Row(children: [
            AppIcon('search', size: 16, color: Desk.railText),
            const SizedBox(width: 9),
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: (_) => _set(() {}),
                cursorColor: AppColors.fg1,
                cursorWidth: 1.5,
                style: sans(14, color: Desk.listText),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Search artifacts',
                  hintMaxLines: 1,
                  hintStyle: sans(14, color: Desk.railText),
                ),
              ),
            ),
            if (_searching || _search.text.isNotEmpty)
              ReaderIconButton('x',
                  size: 28,
                  iconSize: 14,
                  tooltip: _searching ? 'Close search' : 'Clear',
                  onTap: _closeSearch),
          ]),
        ),
      );

  /// What stands in for the items when there are none to show.
  Widget? _note() {
    final (String title, String body, Widget? action)? note;
    if (_all == null) {
      if (!_failed) return const Center(child: DelayedSpinner(size: 22));
      note = (
        "Couldn't load artifacts",
        'Check the connection and try again.',
        DeskRetry(onTap: () => unawaited(_load()))
      );
    } else if (_all!.isEmpty) {
      note =
          ('No artifacts', 'What you and your agents make appears here.', null);
    } else if (_shown.isEmpty) {
      note = ('No matches', 'Try another search or type.', null);
    } else {
      note = null;
    }
    if (note == null) return null;
    final (title, body, action) = note;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Semantics(
          liveRegion: true,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(title,
                textAlign: TextAlign.center,
                style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                    .copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(body,
                textAlign: TextAlign.center,
                style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
            if (action != null) ...[const SizedBox(height: 12), action],
          ]),
        ),
      ),
    );
  }

  // Reader ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _readerKeys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: _open == null ? _gallery() : _artifact(_open!),
      );

  Widget _gallery() => Column(children: [
        ToastAvoid(child: _galleryHeader()),
        Expanded(
          child: ArtifactGallery(
            client: widget.client,
            previews: _previews,
            cards: _shown,
            grid: _grid,
            draft: _draft,
            onOpen: _show,
            onMenu: (c, point) => unawaited(_menu(c, point)),
            onNewCanvas: _createCanvas,
            row: _row,
            note: _note(),
          ),
        ),
      ]);

  Widget _galleryHeader() {
    int count(String? kind) =>
        filterArtifactCards(_all ?? const [], query: _search.text, kind: kind)
            .length;
    return ReaderHeader(
      // Tabs carry their own padding, so the band takes its tighter inset.
      leading: const [SizedBox.shrink()],
      child: Row(children: [
        const SizedBox(width: 4),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 2, children: [
              // While searching, kinds with no matches step aside.
              for (final (kind, label) in artifactKinds)
                if (kind == null ||
                    _kind == kind ||
                    _search.text.trim().isEmpty ||
                    count(kind) > 0)
                  _KindTab(
                    key: ValueKey('artifacts-kind-${kind ?? 'all'}'),
                    label: _all == null ? label : '$label ${count(kind)}',
                    selected: _kind == kind,
                    onTap: () => _set(() => _kind = kind),
                  ),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        if (_searching)
          SizedBox(width: 240, child: _searchField())
        else
          ReaderIconButton('search', tooltip: 'Search artifacts', onTap: () {
            _set(() => _searching = true);
            WidgetsBinding.instance
                .addPostFrameCallback((_) => _searchFocus.requestFocus());
          }),
        const SizedBox(width: 10),
        ReaderIconButton(_grid ? 'list' : 'grid',
            key: const ValueKey('artifacts-view'),
            tooltip: _grid ? 'Show as list' : 'Show as grid',
            onTap: () => _set(() => _grid = !_grid)),
        const SizedBox(width: 10),
        _NewCanvasButton(
            onTap: _creating ? null : () => unawaited(_newCanvas())),
      ]),
    );
  }

  Widget _artifact(ArtifactCard c) {
    final list = [for (final s in _sections) ...s.$2];
    final at = list.indexWhere((x) => x.id == c.id);
    final leading = [
      ReaderIconButton('chevron-up',
          tooltip: 'Previous', onTap: at > 0 ? () => _step(-1) : null),
      ReaderIconButton('chevron-down',
          tooltip: 'Next', onTap: at + 1 < list.length ? () => _step(1) : null),
    ];
    final full = ReaderIconButton(_full ? 'minimize' : 'expand',
        key: const ValueKey('artifact-full'),
        tooltip: _full ? 'Show the list' : 'Open full view',
        onTap: () => _set(() => _full = !_full));
    final source = artifactSource(c, _agentNames);
    final doc = c.documentRef;
    if (doc != null) {
      return ArtifactViewer(
        key: ValueKey('artifact-preview-${c.id}'),
        client: widget.client,
        session: doc.session,
        id: doc.id,
        pane: ArtifactPane(leading: leading, source: source, actions: [full]),
      );
    }
    return Column(children: [
      ReaderHeader(leading: leading, detail: source, actions: [
        if (c.isCanvas)
          ReaderTextButton('Open canvas',
              icon: 'external-link',
              onTap: () => openArtifactCard(context, widget.client, c)),
        full,
      ]),
      Expanded(child: _still(c)),
    ]);
  }

  /// A canvas as a picture; its own screen has the tools.
  Widget _still(ArtifactCard c) {
    final note = PreviewNotice(
      icon: artifactType(c).icon,
      title: c.displayTitle,
      line: c.isCanvas
          ? 'Open the canvas to see it.'
          : "This file can't be shown here.",
    );
    final thumb = c.thumbUrl ?? '';
    if (thumb.isEmpty) return note;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Semantics(
        image: true,
        label: c.displayTitle,
        child: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image(
              image: widget.client.canvasImage(thumb, rev: c.rev),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => note,
            ),
          ),
        ),
      ),
    );
  }
}

/// A type in the gallery's header, with its count.
class _KindTab extends StatelessWidget {
  const _KindTab(
      {super.key,
      required this.label,
      required this.selected,
      required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: label,
        selected: selected,
        onTap: onTap,
        radius: 9,
        fill: selected ? Desk.tabSelected : null,
        hoverFill: selected ? Desk.tabSelected : AppColors.surface3,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(label,
                maxLines: 1,
                softWrap: false,
                style: sans(13.5,
                    height: 20 / 13.5,
                    weight: FontWeight.w500,
                    color: selected ? Desk.onSelected : Desk.readerHeaderText)),
          ),
        ),
      );
}

class _NewCanvasButton extends StatelessWidget {
  const _NewCanvasButton({required this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: 'New canvas',
        onTap: onTap,
        radius: 9,
        fill: AppColors.accent,
        hoverFill: AppColors.accent.withValues(alpha: 0.88),
        child: Stack(children: [
          const Positioned.fill(child: ReaderPrimaryEdge(radius: 9)),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text('New canvas',
                  maxLines: 1,
                  softWrap: false,
                  style: sans(13.5,
                      height: 20 / 13.5,
                      weight: FontWeight.w500,
                      color: AppColors.accentFg)),
            ),
          ),
        ]),
      );
}

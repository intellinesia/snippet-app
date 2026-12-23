import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../command_palette.dart';
import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'desk_lines.dart';
import 'desk_press.dart';

enum _Scope {
  all('All', null),
  sessions('Sessions', {PaletteKind.tab, PaletteKind.chat}),
  commands('Commands',
      {PaletteKind.session, PaletteKind.command, PaletteKind.setting}),
  files('Files', {PaletteKind.file}),
  people('People', {PaletteKind.agent});

  const _Scope(this.label, this.kinds);
  final String label;
  final Set<PaletteKind>? kinds;
}

const _prefixes = <String, (_Scope, Set<PaletteKind>)>{
  '>': (
    _Scope.commands,
    {PaletteKind.session, PaletteKind.command, PaletteKind.setting}
  ),
  '/': (_Scope.files, {PaletteKind.file}),
  '@': (_Scope.people, {PaletteKind.agent}),
  '#': (_Scope.all, {PaletteKind.pr}),
};

String _groupOf(PaletteKind k) => switch (k) {
      PaletteKind.session || PaletteKind.command => 'Actions',
      PaletteKind.tab || PaletteKind.chat => 'Sessions',
      PaletteKind.agent => 'People',
      _ => k.label,
    };

const _order = [
  'Sessions',
  'Actions',
  'Files',
  'Pull requests',
  'People',
  'Tasks',
  'Artifacts',
  'Terminals',
  'Settings',
];

bool _isCommand(PaletteItem i) =>
    i.kind == PaletteKind.session || i.kind == PaletteKind.command;

/// A source that did not load, in its group's place.
class _Failed {
  const _Failed(this.source);
  final PaletteSource source;
  String get id => 'retry:${source.kind.name}';
}

/// Desktop search over everything the window can open or do. Focus stays in the
/// field; the bar marks what Enter acts on.
class DeskPalette extends StatefulWidget {
  const DeskPalette(
      {super.key,
      required this.items,
      required this.sources,
      this.initialQuery = ''});
  final List<PaletteItem> items;
  final List<PaletteSource> sources;
  final String initialQuery;

  @override
  State<DeskPalette> createState() => _DeskPaletteState();
}

class _DeskPaletteState extends State<DeskPalette> {
  static const _perGroup = 5;
  static const _perScope = 50;

  late final _text = TextEditingController(text: widget.initialQuery);
  late String _typed = _text.text;
  _Scope _scope = _Scope.all;

  final _loaded = <PaletteKind, List<PaletteItem>>{};
  final _loading = <PaletteKind>{};
  final _failed = <PaletteKind>{};
  List<String>? _recent;

  /// Late results must not move what Enter acts on, so both are kept by id
  /// until the search changes.
  String? _picked;
  String? _best;

  bool _slow = false;
  Timer? _slowTimer;
  List<Object> _rows = const [];
  final _activeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      if (_text.text == _typed) return;
      setState(() {
        _typed = _text.text;
        _picked = _best = null;
      });
    });
    loadPaletteRecent().then((r) {
      if (mounted) setState(() => _recent = r);
    });
    widget.sources.forEach(_load);
    _slowTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _load(PaletteSource s) {
    _loading.add(s.kind);
    _failed.remove(s.kind);
    s.load().then((items) {
      if (!mounted) return;
      setState(() {
        _loaded[s.kind] = items;
        _loading.remove(s.kind);
      });
    }, onError: (_) {
      if (!mounted) return;
      setState(() {
        _loading.remove(s.kind);
        _failed.add(s.kind);
      });
    });
  }

  /// The scope lit, the kinds searched (null for all) and the words.
  (_Scope, Set<PaletteKind>?, String) get _search {
    final raw = _text.text.trimLeft();
    final prefix = raw.isEmpty ? null : _prefixes[raw[0]];
    if (prefix != null) return (prefix.$1, prefix.$2, raw.substring(1).trim());
    return (_scope, _scope.kinds, raw.trim());
  }

  void _setScope(_Scope to) {
    final words = _search.$3;
    setState(() {
      _scope = to;
      _picked = _best = null;
    });
    if (_prefixes.containsKey(_text.text.trimLeft().characters.firstOrNull)) {
      _text.value = TextEditingValue(
          text: words, selection: TextSelection.collapsed(offset: words.length));
    }
  }

  void _stepScope(int by) {
    const all = _Scope.values;
    _setScope(all[(_search.$1.index + by) % all.length]);
  }

  Iterable<PaletteItem> get _all =>
      widget.items.followedBy(_loaded.values.expand((l) => l));

  List<Object> _build() {
    final recent = _recent;
    if (recent == null) return const [];
    final (scope, kinds, words) = _search;
    if (words.isNotEmpty) return _matches(kinds, words.toLowerCase(), recent);
    final rows = <Object>[];
    void group(String label, Iterable<PaletteItem> items, int cap) {
      final list = items.take(cap).toList();
      if (list.isEmpty) return;
      rows
        ..add(label)
        ..addAll(list);
    }

    final actions = [
      for (final i in widget.items)
        if (i.action != null) i
    ]..sort((a, b) => a.action!.compareTo(b.action!));
    if (kinds == null) {
      final byId = {for (final i in _all) i.id: i};
      final seen = [
        for (final id in recent)
          if (byId[id] case final item? when !item.risky && !item.starter) item
      ].take(_perGroup).toList();
      group('Recent', seen, _perGroup);
      group('Actions', actions.where((i) => i.starter), _perGroup);
      group(
          'Open sessions',
          widget.items.where((i) =>
              _Scope.sessions.kinds!.contains(i.kind) && !seen.contains(i)),
          _perGroup);
      return rows;
    }
    if (scope == _Scope.commands) {
      Iterable<PaletteItem> rest(PaletteKind k) =>
          widget.items.where((i) => i.kind == k && i.action == null);
      final here = rest(PaletteKind.session);
      group('Actions', actions, _perScope);
      group(
          'This session',
          here.where((i) => !i.risky).followedBy(here.where((i) => i.risky)),
          _perScope);
      group('Go to', rest(PaletteKind.command), _perScope);
      group('Settings', rest(PaletteKind.setting), _perScope);
      return rows;
    }
    for (final label in _order) {
      group(
          label,
          _all.where(
              (i) => kinds.contains(i.kind) && _groupOf(i.kind) == label),
          _perScope);
      rows.addAll(_unsettled(kinds, label));
    }
    return rows;
  }

  List<Object> _matches(
      Set<PaletteKind>? kinds, String words, List<String> recent) {
    final tokens = words.split(RegExp(r'\s+'));
    final scored = [
      for (final i in _all)
        if (kinds?.contains(i.kind) ?? true)
          if (paletteScore(i, tokens, recent) case final s?) (item: i, score: s)
    ]..sort((a, b) => b.score.compareTo(a.score));
    final items = [for (final s in scored) s.item];
    final best = items.where((i) => i.id == _best).firstOrNull ??
        items
            .where((i) => _isCommand(i) && i.title.toLowerCase() == words)
            .firstOrNull ??
        items.firstOrNull;
    _best = best?.id;
    final cap = kinds == null ? _perGroup : _perScope;
    return [
      if (best != null) ...['Best match', best],
      for (final label in _order) ...[
        ...() {
          final of = items
              .where((i) => i != best && _groupOf(i.kind) == label)
              .take(cap);
          return [if (of.isNotEmpty) label, ...of];
        }(),
        ..._unsettled(kinds, label),
      ],
    ];
  }

  Iterable<Object> _unsettled(Set<PaletteKind>? kinds, String label) sync* {
    for (final s in widget.sources) {
      if (_groupOf(s.kind) != label || !(kinds?.contains(s.kind) ?? true)) {
        continue;
      }
      if (_failed.contains(s.kind)) yield _Failed(s);
      if (_loading.contains(s.kind) && _slow) yield '$label, searching';
    }
  }

  static String? _id(Object row) => switch (row) {
        final PaletteItem i => i.id,
        final _Failed f => f.id,
        _ => null,
      };

  List<Object> get _stops => [
        for (final r in _rows)
          if (_id(r) != null) r
      ];

  /// What Enter acts on. With nothing typed that is never a risky row unless
  /// the arrows chose it.
  Object? _active() {
    final stops = _stops;
    final kept = stops.where((r) => _id(r) == _picked).firstOrNull;
    if (kept != null) return kept;
    final typed = _search.$3.isNotEmpty;
    return stops
        .where((r) => typed || r is! PaletteItem || !r.risky)
        .firstOrNull;
  }

  bool get _canBroaden {
    final (_, kinds, words) = _search;
    return _stops.isEmpty &&
        words.isNotEmpty &&
        kinds != null &&
        !_loading.any(kinds.contains);
  }

  void _move(int by) {
    final stops = _stops;
    if (stops.isEmpty) return;
    final at = stops.indexWhere((r) => _id(r) == _picked);
    final to = at < 0 ? (by > 0 ? 0 : stops.length - 1) : at + by;
    setState(() => _picked = _id(stops[to % stops.length]));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _activeKey.currentContext;
      if (!mounted || row == null) return;
      for (final edge in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(row, alignmentPolicy: edge);
      }
    });
  }

  void _run(PaletteItem item) {
    if (!item.risky) rememberPaletteItem(item.id);
    Navigator.pop(context);
    item.run();
  }

  void _enter() {
    if (_canBroaden) return _setScope(_Scope.all);
    switch (_active()) {
      case final PaletteItem i:
        _run(i);
      case final _Failed f:
        setState(() => _load(f.source));
    }
  }

  void _close() {
    // The opener shows that it has focus again.
    movingByKeyboard.value = true;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    _rows = _build();
    final active = _active();
    _picked ??= active == null ? null : _id(active);
    final (scope, kinds, words) = _search;
    final broaden = _canBroaden;
    final waiting =
        _recent == null || _loading.any((k) => kinds?.contains(k) ?? true);
    SingleActivator once(LogicalKeyboardKey key, {bool main = false}) =>
        SingleActivator(key,
            meta: main && kMacOS,
            control: main && !kMacOS,
            includeRepeats: false);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _move(1),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
            _move(-1),
        const SingleActivator(LogicalKeyboardKey.tab): () => _stepScope(1),
        const SingleActivator(LogicalKeyboardKey.tab, shift: true): () =>
            _stepScope(-1),
        // The shell reads the held Cmd or Ctrl and reuses the active tab.
        for (final key in const [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter
        ]) ...{
          once(key): _enter,
          once(key, main: true): _enter,
        },
        const SingleActivator(LogicalKeyboardKey.escape): _close,
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(),
          _scopes(scope),
          Flexible(
            child: _rows.isEmpty
                ? _nothing(scope, words, broaden, waiting)
                : SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final r in _rows)
                          _row(r, active != null && _id(r) == _id(active)),
                      ],
                    ),
                  ),
          ),
          _hints(broaden ? 'Search' : _verb(active)),
        ],
      ),
    );
  }

  static String? _verb(Object? active) => switch (active) {
        final PaletteItem i => _isCommand(i) ? 'Run' : 'Open',
        _Failed() => 'Retry',
        _ => null,
      };

  Widget _field() => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border))),
        child: Row(children: [
          AppIcon('search', size: 18, color: AppColors.fg2),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _text,
              autofocus: true,
              cursorColor: AppColors.fg1,
              cursorWidth: 1,
              style: deskLineText(size: 15),
              // Enter belongs to the list; the field must not give up focus.
              onEditingComplete: () {},
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: 'Search or jump to',
                hintStyle: deskLineText(size: 15, color: AppColors.fg3),
              ),
            ),
          ),
        ]),
      );

  Widget _scopes(_Scope on) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ExcludeFocus(
                child: Row(children: [
                  for (final s in _Scope.values) ...[
                    if (s.index > 0) const SizedBox(width: 2),
                    DeskPress(
                      label: s.label,
                      selected: s == on,
                      onTap: () => _setScope(s),
                      builder: (context, state) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                            color: s == on
                                ? Desk.tabSelected
                                : state.hover
                                    ? Desk.hoverFill
                                    : null,
                            borderRadius: BorderRadius.circular(7)),
                        child: Text(s.label,
                            style: deskLineText(
                                size: 12,
                                weight: s == on ? W.label : null,
                                color:
                                    s == on ? AppColors.fg1 : AppColors.fg2)),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _row(Object r, bool active) {
    final key = active ? _activeKey : null;
    switch (r) {
      case final PaletteItem i:
        final best = i.id == _best;
        return DeskLine(
          key: key,
          icon: i.icon,
          title: i.title,
          detail: best && _isCommand(i)
              ? 'Command'
              : _rows.first == 'Recent' && i.recentDetail != null
                  ? i.recentDetail!
                  : i.subtitle.isNotEmpty
                      ? i.subtitle
                      : spokenKeys(i.shortcut),
          active: active,
          onTap: () => _run(i),
          // The pointer lights a risky row but never aims Enter at it.
          onHover: i.risky || active
              ? null
              : () => setState(() => _picked = i.id),
        );
      case final _Failed f:
        return DeskLineNote(
          key: key,
          '${_groupOf(f.source.kind)} could not load',
          action: DeskLineAct('Retry',
              focused: active,
              onTap: () => setState(() => _load(f.source))),
        );
      default:
        return DeskLineGroup(r as String);
    }
  }

  Widget _nothing(_Scope scope, String words, bool broaden, bool waiting) {
    if (waiting) return const SizedBox(height: 36);
    final what = scope == _Scope.all ? 'results' : scope.label.toLowerCase();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(36),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
            words.isEmpty
                ? 'No $what here yet'
                : 'No matches for “$words”',
            textAlign: TextAlign.center,
            style: deskLineText()),
        if (broaden) ...[
          const SizedBox(height: 14),
          DeskLineAct('Search everything', focused: true, onTap: _enter),
        ],
      ]),
    );
  }

  Widget _hints(String? verb) {
    Widget hint(String keys, String what) => Text('$keys  $what',
        style: deskLineText(size: 12, color: AppColors.fg3));
    return ExcludeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.border))),
        child: Row(children: [
          Expanded(
            child: Wrap(spacing: 18, children: [
              hint('↑ ↓', 'Move'),
              if (verb != null) hint('Enter', verb),
            ]),
          ),
          hint('Esc', 'Close'),
        ]),
      ),
    );
  }
}

/// The palette's place in the window: 96 from the top, or nearly the full width
/// of a narrow one.
class DeskPaletteFrame extends StatelessWidget {
  const DeskPaletteFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final narrow = window.width < 640 + 2 * 24;
    final top = narrow ? 64.0 : 96.0;
    final radius = BorderRadius.circular(12);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: 640,
              maxHeight: math.min(650, math.max(200, window.height - top - 16))),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: radius,
              border: Border.all(
                  color: AppColors.border2,
                  strokeAlign: BorderSide.strokeAlignOutside),
              boxShadow: Desk.paletteShadow,
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ),
        ),
      ),
    );
  }
}
